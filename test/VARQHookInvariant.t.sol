// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {Currency as V4Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {VARQExactIOBase} from "./VARQExactIO.t.sol";
import {OutsiderSwapper} from "./OutsiderSwapper.sol";
import {PrepaySwapper} from "test/utils/PrepaySwapper.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice An outsider that tries every door on a currency's VARQ pool: swaps through the pool, in both directions,
/// exact-in and exact-out, with any price limit and hook data; liquidity adds and donations on its key; the hook's
/// own entry points called straight, as if by the PoolManager; the opening of a second pool that names the hook;
/// the core's swap doors called outside a lock; and gifts of tokens and ERC-6909 claims to the hook, which anyone can
/// make and which the hook must not act on. Every door but the swaps and the gifts is refused.
/// @dev A refusal is the expected outcome, so the refused doors are called with a low-level `call` and a success is
/// recorded rather than reverted on, for the reason `ssAMMInvariant.t.sol` gives: a reverting assertion inside a
/// handler is discarded under `fail_on_revert = false`. No handler function reverts, so the campaign runs with
/// `fail_on_revert` on.
contract VARQOutsiderHandler is Test {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for V4Currency;

    /// @dev The largest exact-in USDC an outsider swap draws, USDC 6 dp: five million dollars
    uint256 internal constant MAX_USDC_IN = 5_000_000e6;
    /// @dev The largest exact-out FT an outsider swap draws, WAD
    uint256 internal constant MAX_FT_OUT = 1e27;
    /// @dev The largest exact-out USDC an outsider swap draws, USDC 6 dp
    uint256 internal constant MAX_USDC_OUT = 200_000e6;
    /// @dev The largest gift of USDC tokens or claims, USDC 6 dp
    uint256 internal constant MAX_GIFT = 1_000_000e6;
    /// @dev The swap modes: bit 0 set for FT in, bit 1 set for exact-out
    uint256 internal constant MODES = 4;

    MetaVifi internal immutable metaVifi;
    PrepaySwapper internal immutable trader;
    OutsiderSwapper internal immutable raw;
    bytes32 internal immutable id;
    PoolKey internal key;
    VARQHook internal immutable hook;
    IERC20 internal immutable usdc;
    IERC20 internal immutable ft;
    IPoolManager internal immutable pm;

    /// @notice Set if any refused door went through
    bool public ghost_refusedDoorSucceeded;
    /// @notice Set if any refused door moved the currency's books, the pools' or the hook's custody
    bool public ghost_refusedDoorMovedSomething;
    /// @notice Set if a served swap was not exact, or left the hook holding or owing anything
    bool public ghost_swapBroke;

    /// @notice Swaps served and refused, by mode
    uint256[4] public swapsServed;
    uint256[4] public swapsRefused;
    /// @notice Swaps that settle their input last, served and refused
    uint256 public settledLastServed;
    uint256 public settledLastRefused;
    /// @notice Calls made of each refused door
    uint256 public addLiquidityCalls;
    uint256 public donateCalls;
    uint256 public initializeCalls;
    uint256 public hookCalls;
    uint256 public coreCalls;
    /// @notice Gifts to the hook that went through
    uint256 public giftedUsdc;
    uint256 public giftedFt;
    uint256 public giftedUsdcClaims;
    uint256 public giftedFtClaims;

    constructor(MetaVifi metaVifi_, PrepaySwapper trader_, OutsiderSwapper raw_, bytes32 id_, IPoolManager pm_) {
        metaVifi = metaVifi_;
        trader = trader_;
        raw = raw_;
        id = id_;
        pm = pm_;
        DataTypes.Currency memory c = metaVifi_.currency(id_);
        key = c.varqKey;
        hook = VARQHook(address(c.varqKey.hooks));
        usdc = IERC20(Addresses.USDC);
        ft = IERC20(address(c.ft));
    }

    /// @notice Drives every door once with fixed inputs, so the campaign's counters are never seed-dependent. Called
    /// once by the test's setUp: the swaps go first in an order that leaves the trader FT to sell
    function prelude() external {
        swap(1_000e6, 0, 0, "");
        swap(1_000e18, 2, 0, "");
        swap(1_000e18, 1, 0, "");
        swap(10e6, 3, 0, "");
        addLiquidity(1e18);
        donate(1e18, 1e18);
        initializeSecondPool(3000, 60, 1 << 96, 0);
        callHook(0, 1);
        coreOutsideLock(1_000e6, false);
        giveTokens(1_000e6, true);
        giveTokens(1_000e18, false);
        giveClaims(1_000e6, false);
        giveClaims(1_000e18, true);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The door that is open: swaps              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice A swap through the pool with its maximum input settled first. `mode` picks the direction and the
    /// kind, `limit` and `hookData` are passed through as given
    function swap(uint256 sizeSeed, uint8 mode, uint160 limit, bytes memory hookData) public {
        uint256 m = mode % MODES;
        bool expanding = m & 1 == 0;
        bool exactOut = m & 2 != 0;
        address tokenIn = expanding ? address(usdc) : address(ft);
        uint256 held = IERC20(tokenIn).balanceOf(address(trader));
        if (held == 0) return;

        int256 amount;
        uint256 maxIn = held;
        if (exactOut) {
            amount = int256(bound(sizeSeed, 1, expanding ? MAX_FT_OUT : MAX_USDC_OUT));
        } else {
            uint256 input = bound(sizeSeed, 1, expanding && held > MAX_USDC_IN ? MAX_USDC_IN : held);
            amount = -int256(input);
            maxIn = input;
        }

        PrepaySwapper.Swap memory s = PrepaySwapper.Swap({
            key: key,
            tokenIn: tokenIn,
            tokenOut: expanding ? address(ft) : address(usdc),
            amountSpecified: amount,
            maxIn: maxIn,
            recipient: address(trader),
            sqrtPriceLimitX96: limit,
            hookData: hookData
        });
        (bool ok, bytes memory ret) = address(trader).call(abi.encodeCall(PrepaySwapper.swap, (s)));
        if (!ok) {
            swapsRefused[m]++;
            return;
        }
        swapsServed[m]++;
        (uint256 paid, uint256 received) = abi.decode(ret, (uint256, uint256));

        bool exact = exactOut ? received == uint256(amount) : paid == uint256(-amount);
        PrepaySwapper.Reading memory r = trader.reading();
        // Whatever an outsider gave the hook sits in it untouched: the swap itself leaves nothing there
        bool hookEmpty = r.hookDeltaIn == 0 && r.hookDeltaOut == 0 && r.synced == address(0)
            && r.hookBalanceIn == _gifted(IERC20(tokenIn)) && r.hookBalanceOut == _gifted(IERC20(s.tokenOut));
        if (!exact || !hookEmpty) ghost_swapBroke = true;
    }

    /// @notice A swap that pays its input after the swap, from the outsider's own balance, the way a router that
    /// settles last does. It may be refused when the PoolManager holds too little of the input
    function swapSettlingLast(uint256 sizeSeed, bool zeroForOne, bool exactOut) external {
        int256 size = int256(bound(sizeSeed, 1, 1_000e6));
        (bool ok,) = address(raw).call(abi.encodeCall(OutsiderSwapper.swap, (key, zeroForOne, exactOut ? size : -size)));
        if (ok) settledLastServed++;
        else settledLastRefused++;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The doors that are shut                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function addLiquidity(uint256 liquiditySeed) public {
        addLiquidityCalls++;
        _refused(
            address(raw), abi.encodeCall(OutsiderSwapper.addLiquidity, (key, uint128(bound(liquiditySeed, 1, 1e24))))
        );
    }

    function donate(uint256 amount0Seed, uint256 amount1Seed) public {
        donateCalls++;
        _refused(
            address(raw),
            abi.encodeCall(
                OutsiderSwapper.donate, (key, bound(amount0Seed, 0, 1_000e18), bound(amount1Seed, 0, 1_000e18))
            )
        );
    }

    /// @notice Opens a second pool that names the hook, over any two of the currency's tokens, at any fee, tick
    /// spacing and price
    function initializeSecondPool(uint24 feeSeed, uint24 spacingSeed, uint160 priceSeed, uint8 pairSeed) public {
        initializeCalls++;
        DataTypes.Currency memory c = metaVifi.currency(id);
        address[3] memory tokens = [address(usdc), address(ft), address(c.rt)];
        address a = tokens[uint256(pairSeed) % 3];
        address b = tokens[(uint256(pairSeed) + 1) % 3];
        PoolKey memory k = PoolKey({
            currency0: V4Currency.wrap(a < b ? a : b),
            currency1: V4Currency.wrap(a < b ? b : a),
            fee: uint24(bound(feeSeed, 0, 1_000_000)),
            tickSpacing: int24(int256(bound(spacingSeed, 1, uint256(int256(type(int16).max))))),
            hooks: IHooks(address(hook))
        });
        uint160 price = uint160(bound(priceSeed, TickMath.MIN_SQRT_PRICE, TickMath.MAX_SQRT_PRICE - 1));
        _refused(address(pm), abi.encodeCall(IPoolManager.initialize, (k, price)));
    }

    /// @notice One of the hook's own entry points, called by an account that is not the PoolManager
    function callHook(uint8 which, uint256 seed) public {
        hookCalls++;
        uint256 w = which % 6;
        bytes memory data;
        if (w == 0) {
            data = abi.encodeCall(VARQHook.bind, (bytes32(seed)));
        } else if (w == 1) {
            address token = seed % 2 == 0 ? address(usdc) : address(ft);
            data = abi.encodeCall(VARQHook.varqCallback, (bytes32(seed), token, bound(seed, 1, 1e12), ""));
        } else if (w == 2 || w == 3) {
            int256 size = int256(bound(seed, 1, 1_000e6));
            SwapParams memory p = SwapParams({
                zeroForOne: seed % 2 == 0,
                amountSpecified: w == 2 ? -size : size,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            });
            data = abi.encodeCall(IHooks.beforeSwap, (address(this), key, p, ""));
        } else if (w == 4) {
            data = abi.encodeCall(IHooks.beforeInitialize, (address(this), key, uint160(bound(seed, 1, 1 << 96))));
        } else {
            ModifyLiquidityParams memory p =
                ModifyLiquidityParams({tickLower: -60, tickUpper: 60, liquidityDelta: 1e18, salt: bytes32(seed)});
            data = abi.encodeCall(IHooks.beforeAddLiquidity, (address(this), key, p, ""));
        }
        _refused(address(hook), data);
    }

    /// @notice The core's swap doors, called outside a lock
    function coreOutsideLock(uint256 amountSeed, bool expanding) public {
        coreCalls++;
        int256 amount = int256(bound(amountSeed, 1, 1_000_000e6));
        if (amountSeed % 2 == 0) amount = -amount;
        bytes memory data = expanding
            ? abi.encodeCall(MetaVifi.expansion, (id, amount, address(this), ""))
            : abi.encodeCall(MetaVifi.contraction, (id, amount, address(this), ""));
        _refused(address(metaVifi), data);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Gifts, which anyone may make            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Sends the hook USDC or FT tokens. The hook does not read its own balance, so it cannot act on them
    function giveTokens(uint256 amountSeed, bool usdcToken) public {
        if (usdcToken) {
            uint256 amount = bound(amountSeed, 1, MAX_GIFT);
            deal(address(usdc), address(this), amount, true);
            usdc.transfer(address(hook), amount);
            giftedUsdc += amount;
        } else {
            uint256 amount = bound(amountSeed, 0, ft.balanceOf(address(trader)) / 2);
            if (amount == 0) return;
            trader.send(address(ft), address(hook), amount);
            giftedFt += amount;
        }
    }

    /// @notice Gives the hook ERC-6909 claims of one of the pool's tokens
    function giveClaims(uint256 amountSeed, bool ftSide) public {
        address token = ftSide ? address(ft) : address(usdc);
        uint256 amount = bound(amountSeed, 0, IERC20(token).balanceOf(address(raw)) / 2);
        if (amount == 0) return;
        bool currency1 = V4Currency.unwrap(key.currency1) == token;
        (bool ok,) =
            address(raw).call(abi.encodeCall(OutsiderSwapper.mintClaimsTo, (key, address(hook), currency1, amount)));
        if (!ok) return;
        if (ftSide) giftedFtClaims += amount;
        else giftedUsdcClaims += amount;
    }

    /// @notice What the hook holds that outsiders gave it, per token
    function _gifted(IERC20 token) internal view returns (uint256) {
        return token == usdc ? giftedUsdc : giftedFt;
    }

    /// @dev Calls a door that must be refused, and notes if it went through or moved anything
    function _refused(address target, bytes memory data) internal {
        bytes32 before_ = fingerprint();
        (bool ok,) = target.call(data);
        if (ok) ghost_refusedDoorSucceeded = true;
        if (fingerprint() != before_) ghost_refusedDoorMovedSomething = true;
    }

    /// @notice The currency's entry and supplies, the core's, the PoolManager's and the hook's balances and claims of
    /// every token of the pools, and the vpAMM's ledger
    function fingerprint() public view returns (bytes32) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        (uint256 r0, uint256 r1) = IvpAMMHook(address(c.vpammKey.hooks)).reserves(c.vpammKey.toId());
        return keccak256(abi.encode(c, c.ft.totalSupply(), c.rt.totalSupply(), _balances(c), r0, r1));
    }

    /// @dev The core's, the PoolManager's and the hook's balances of the three tokens, and the hook's claims
    function _balances(DataTypes.Currency memory c) internal view returns (bytes32) {
        address[3] memory holders = [address(metaVifi), address(pm), address(hook)];
        uint256[] memory seen = new uint256[](11);
        for (uint256 i = 0; i < 3; i++) {
            seen[3 * i] = usdc.balanceOf(holders[i]);
            seen[3 * i + 1] = c.ft.balanceOf(holders[i]);
            seen[3 * i + 2] = c.rt.balanceOf(holders[i]);
        }
        seen[9] = pm.balanceOf(address(hook), V4Currency.wrap(address(usdc)).toId());
        seen[10] = pm.balanceOf(address(hook), V4Currency.wrap(address(c.ft)).toId());
        return keccak256(abi.encode(seen));
    }
}

/// @notice The outsider-door property of the VARQ hook as a campaign: across any sequence of outsider operations on a
/// currency's VARQ pool, every door but the swap is refused and moves nothing, every served swap is exact and leaves the
/// hook holding and owing nothing, the hook holds only what outsiders gave it, and the core's locations and the
/// vpAMM's ledger hold after every call.
/// @dev The swaps move the core's books on purpose, so no invariant holds them fixed. What a swap may not do is
/// touch the hook, and what a refused door may not do is touch anything.
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract VARQHookInvariantTest is VARQExactIOBase {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for V4Currency;

    /// @dev The USDC the trader and the outsider start with, USDC 6 dp: a billion dollars
    uint256 internal constant START_USDC = 1e15;

    VARQOutsiderHandler internal handler;
    PrepaySwapper internal trader;
    OutsiderSwapper internal raw;
    /// @dev The other currency's entry and supplies as setUp left them
    bytes32 internal untouchedAtStart;

    function setUp() public override {
        super.setUp();
        trader = new PrepaySwapper(IPoolManager(Addresses.POOL_MANAGER));
        raw = new OutsiderSwapper(IPoolManager(Addresses.POOL_MANAGER));
        fundUSDC(address(trader), START_USDC);
        fundUSDC(address(raw), START_USDC);
        handler = new VARQOutsiderHandler(metaVifi, trader, raw, idFee, IPoolManager(Addresses.POOL_MANAGER));

        // The outsider's FT: bought through the pool and handed over, so the FT supply stays whole
        _buyFt(trader, 50_000e6);
        trader.send(address(_ft(idFee)), address(raw), _ft(idFee).balanceOf(address(trader)) / 4);

        handler.prelude();
        untouchedAtStart = _entryOf(id);

        // One fixed sender: a random one per call is an uncached archive read each time on the fork
        targetSender(makeAddr("invariantSender"));
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](9);
        selectors[0] = VARQOutsiderHandler.swap.selector;
        selectors[1] = VARQOutsiderHandler.swapSettlingLast.selector;
        selectors[2] = VARQOutsiderHandler.addLiquidity.selector;
        selectors[3] = VARQOutsiderHandler.donate.selector;
        selectors[4] = VARQOutsiderHandler.initializeSecondPool.selector;
        selectors[5] = VARQOutsiderHandler.callHook.selector;
        selectors[6] = VARQOutsiderHandler.coreOutsideLock.selector;
        selectors[7] = VARQOutsiderHandler.giveTokens.selector;
        selectors[8] = VARQOutsiderHandler.giveClaims.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @dev A currency's entry and supplies, hashed
    function _entryOf(bytes32 cid) internal view returns (bytes32) {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        return keccak256(abi.encode(c, c.ft.totalSupply(), c.rt.totalSupply()));
    }

    /// @dev Buys FT for the trader through the pool with `usdcIn`, to give it something to sell
    function _buyFt(PrepaySwapper t, uint256 usdcIn) internal {
        DataTypes.Currency memory c = metaVifi.currency(idFee);
        t.swap(
            PrepaySwapper.Swap({
                key: c.varqKey,
                tokenIn: Addresses.USDC,
                tokenOut: address(c.ft),
                amountSpecified: -int256(usdcIn),
                maxIn: usdcIn,
                recipient: address(t),
                sqrtPriceLimitX96: 0,
                hookData: ""
            })
        );
    }

    /// @notice The prelude landed every swap mode and gave the hook every kind of gift, and refused every other door:
    /// the counters the invariants below rest on do not depend on the seed
    function test_prelude_drivesEveryDoorOnce() public view {
        for (uint256 m = 0; m < 4; m++) {
            assertEq(handler.swapsServed(m), 1, "each swap mode was served once by the prelude");
        }
        assertEq(handler.addLiquidityCalls(), 1, "addLiquidity driven");
        assertEq(handler.donateCalls(), 1, "donate driven");
        assertEq(handler.initializeCalls(), 1, "initialize driven");
        assertEq(handler.hookCalls(), 1, "the hook driven");
        assertEq(handler.coreCalls(), 1, "the core's doors driven outside a lock");
        assertGt(handler.giftedUsdc(), 0, "USDC given to the hook");
        assertGt(handler.giftedFt(), 0, "FT given to the hook");
        assertGt(handler.giftedUsdcClaims(), 0, "USDC claims given to the hook");
        assertGt(handler.giftedFtClaims(), 0, "FT claims given to the hook");
        assertFalse(handler.ghost_refusedDoorSucceeded(), "no shut door opened in the prelude");
    }

    /// @notice No door but the swaps and the gifts ever went through
    function invariant_noShutDoorOpens() public view {
        assertFalse(handler.ghost_refusedDoorSucceeded(), "a refused door went through");
    }

    /// @notice And a refused door moved nothing: not the currency's books, the pools' or the hook's custody
    function invariant_shutDoorsMoveNothing() public view {
        assertFalse(handler.ghost_refusedDoorMovedSomething(), "a refused door moved something");
    }

    /// @notice Every served swap was exact (the whole input, or exactly the output asked for) and left the hook with
    /// no open delta, no synced currency and only what outsiders gave it
    function invariant_servedSwapsAreExactAndLeaveTheHookAlone() public view {
        assertFalse(handler.ghost_swapBroke(), "a served swap was inexact or touched the hook");
    }

    /// @notice The hook holds exactly what outsiders gave it, as tokens and as claims, however many swaps ran
    function invariant_hookHoldsOnlyWhatOutsidersGaveIt() public view {
        DataTypes.Currency memory c = metaVifi.currency(idFee);
        address hook = address(c.varqKey.hooks);
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        assertEq(_usdc(hook), handler.giftedUsdc(), "the hook's USDC is the gifts");
        assertEq(c.ft.balanceOf(hook), handler.giftedFt(), "the hook's FT is the gifts");
        assertEq(pm.balanceOf(hook, V4Currency.wrap(Addresses.USDC).toId()), handler.giftedUsdcClaims(), "USDC claims");
        assertEq(pm.balanceOf(hook, V4Currency.wrap(address(c.ft)).toId()), handler.giftedFtClaims(), "FT claims");
    }

    /// @notice The core's token locations and headroom hold after every call, and so does the vpAMM's ledger: the
    /// swaps through the VARQ pool run the vpAMM, and nothing an outsider does at the VARQ door unbalances either
    function invariant_theCoresLocationsAndTheVpammLedgerHold() public view {
        DataTypes.Currency memory c = metaVifi.currency(idFee);
        assertEq(c.rt.totalSupply(), c.xR + c.zR, "S_R = X_R + Z_R");
        assertEq(c.zR, c.rt.balanceOf(address(metaVifi)), "Z_R is the RT the core holds");
        assertEq(c.zF, c.ft.balanceOf(address(metaVifi)), "Z_F is the FT the core holds");
        assertGe(c.sU, c.rt.totalSupply() / USDC_TO_WAD, "the headroom is not negative");
        assertEq(VpammReads.ledgerFailure(c, IPoolManager(Addresses.POOL_MANAGER)), "", "the vpAMM ledger");
    }

    /// @notice The other currency, which no outsider touched, is exactly as setUp left it
    function invariant_theUntouchedCurrencyDidNotMove() public view {
        assertEq(_entryOf(id), untouchedAtStart, "the untouched currency's entry or supplies moved");
        DataTypes.Currency memory c = metaVifi.currency(id);
        assertEq(c.rt.totalSupply(), c.xR + c.zR, "S_R = X_R + Z_R");
        assertEq(c.zF, c.ft.balanceOf(address(metaVifi)), "Z_F is the FT the core holds");
        assertEq(VpammReads.ledgerFailure(c, IPoolManager(Addresses.POOL_MANAGER)), "", "the vpAMM ledger");
    }
}
