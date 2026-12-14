// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Test} from "@forge-std/Test.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {OutsiderSwapper} from "./OutsiderSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {VpammReads} from "test/utils/VpammReads.sol";

/// @notice An outsider that tries every pool operation on a currency's vpAMM key at random sizes:
/// swaps in both directions, exact-in and exact-out, settled as tokens or as ERC-6909 claims,
/// liquidity adds and donations, the hook's own `deposit` and `withdraw`, and the opening of a second pool that
/// names the hook. The door refuses each one, so none of them reaches the pool. It also gives the hook ERC-6909
/// claims of either token, which anyone can do and which the pool's ledger must not count.
/// @dev A refusal is the expected outcome, so the calls are made with a low-level `call` and a
/// success is recorded rather than reverted on, for the reason `ssAMMInvariant.t.sol` gives: a
/// reverting assertion inside a handler is discarded under `fail_on_revert = false`.
contract vpAMMOutsiderHandler is Test {
    OutsiderSwapper public outsider;
    PoolKey internal key;
    IvpAMMHook internal immutable hook;
    IPoolManager internal immutable poolManager;

    /// @notice Set if any outsider operation on the vpAMM went through.
    bool public ghost_reachedThePool;

    constructor(OutsiderSwapper outsider_, PoolKey memory key_, IPoolManager poolManager_) {
        outsider = outsider_;
        key = key_;
        hook = IvpAMMHook(address(key_.hooks));
        poolManager = poolManager_;
    }

    function swap(uint256 sizeSeed, bool zeroForOne, bool exactOut, bool toClaims) external {
        int256 size = int256(bound(sizeSeed, 1, 1_000e18));
        int256 amountSpecified = exactOut ? size : -size;
        _try(
            toClaims
                ? abi.encodeCall(outsider.swapToClaims, (key, zeroForOne, amountSpecified))
                : abi.encodeCall(outsider.swap, (key, zeroForOne, amountSpecified))
        );
    }

    function addLiquidity(uint256 liquiditySeed) external {
        _try(abi.encodeCall(outsider.addLiquidity, (key, uint128(bound(liquiditySeed, 1, 1e24)))));
    }

    function donate(uint256 amount0Seed, uint256 amount1Seed) external {
        _try(abi.encodeCall(outsider.donate, (key, bound(amount0Seed, 0, 1_000e18), bound(amount1Seed, 0, 1_000e18))));
    }

    /// @dev The hook's own liquidity entry, called by an address that is not the core, on the real key or on a
    /// made-up key that names the hook
    function hookDeposit(uint256 amount0Seed, uint256 amount1Seed, bool fakeKey, uint24 feeSeed) external {
        PoolKey memory k = fakeKey ? _fakeKey(feeSeed) : key;
        uint256 a0 = bound(amount0Seed, 0, 1_000e18);
        uint256 a1 = bound(amount1Seed, 0, 1_000e18);
        _call(address(hook), abi.encodeCall(IvpAMMHook.deposit, (k, a0, a1)));
    }

    function hookWithdraw(uint256 amount0Seed, uint256 amount1Seed, bool fakeKey, uint24 feeSeed) external {
        PoolKey memory k = fakeKey ? _fakeKey(feeSeed) : key;
        uint256 a0 = bound(amount0Seed, 0, 1_000e18);
        uint256 a1 = bound(amount1Seed, 0, 1_000e18);
        _call(address(hook), abi.encodeCall(IvpAMMHook.withdraw, (k, a0, a1)));
    }

    /// @dev Opens a second pool that names the hook, with a fee and tick spacing of the caller's choosing
    function initializeSecondPool(uint24 feeSeed, uint160 priceSeed) external {
        uint160 price = uint160(bound(priceSeed, TickMath.MIN_SQRT_PRICE, TickMath.MAX_SQRT_PRICE - 1));
        _call(address(poolManager), abi.encodeCall(IPoolManager.initialize, (_fakeKey(feeSeed), price)));
    }

    /// @dev A swap on a made-up key that names the hook
    function swapFakeKey(uint256 sizeSeed, bool zeroForOne, uint24 feeSeed) external {
        int256 size = int256(bound(sizeSeed, 1, 1_000e18));
        _try(abi.encodeCall(outsider.swap, (_fakeKey(feeSeed), zeroForOne, -size)));
    }

    /// @dev Gives the hook ERC-6909 claims of one of the pool's tokens. Not a refusal: the PoolManager lets anyone
    /// mint claims to anyone, so this one is expected to succeed
    function giveClaims(uint256 amountSeed, bool currency1) external {
        uint256 amount = bound(amountSeed, 1, 1_000e18);
        (bool ok,) =
            address(outsider).call(abi.encodeCall(outsider.mintClaimsTo, (key, address(hook), currency1, amount)));
        if (ok) ghost_claimsGiven += 1;
    }

    /// @notice How many claim gifts the hook received.
    uint256 public ghost_claimsGiven;

    /// @dev A key naming the hook that is not the registered one: same tokens, another fee and spacing
    function _fakeKey(uint24 feeSeed) internal view returns (PoolKey memory k) {
        k = key;
        k.fee = uint24(bound(feeSeed, 0, 10_000));
        k.tickSpacing = key.tickSpacing + 1;
    }

    function _try(bytes memory call) internal {
        _call(address(outsider), call);
    }

    function _call(address target, bytes memory call) internal {
        (bool ok,) = target.call(call);
        if (ok) ghost_reachedThePool = true;
    }
}

/// @notice The outsider-swap property as an invariant: across any sequence of outsider pool operations on a
/// currency's vpAMM, `navL()`, which the vifiUSDC strategy reports, never moves.
/// @dev The only ways left to move the vpAMM price are the core's own swaps, inside a paid
/// `expansion` or `contraction`, and those are the live-mark brackets the 2026-09-27 no-gate ruling
/// accepts. They are not handler actions here.
contract vpAMMHookInvariantTest is ForkFixture {
    using PoolIdLibrary for PoolKey;

    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;

    MetaVifi internal metaVifi;
    vpAMMOutsiderHandler internal handler;
    uint256 internal navAtGenesis;
    bytes32 internal id;
    PoolKey internal vpammKey;
    bool internal ftIsCurrency0;
    uint256 internal xRAtGenesis;
    uint256 internal rhoAtGenesis;
    uint256 internal reserve0AtGenesis;
    uint256 internal reserve1AtGenesis;

    function setUp() public override {
        super.setUp();
        address rateSource = _gateFor("NGN");
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        metaVifi.listAdapter(
            address(new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC)),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );

        DataTypes.Currency memory c = metaVifi.currency(id);
        OutsiderSwapper outsider = new OutsiderSwapper(IPoolManager(Addresses.POOL_MANAGER));
        // Both legs in depth, so a refusal is the door's and never an unfunded call.
        deal(address(c.ft), address(outsider), 1_000_000e18);
        deal(address(c.rt), address(outsider), 1_000_000e18);
        handler = new vpAMMOutsiderHandler(outsider, c.vpammKey, IPoolManager(Addresses.POOL_MANAGER));
        navAtGenesis = metaVifi.navL();
        vpammKey = c.vpammKey;
        ftIsCurrency0 = V4Currency.unwrap(c.vpammKey.currency0) == address(c.ft);
        xRAtGenesis = c.xR;
        rhoAtGenesis = VpammReads.rho(vpammKey, ftIsCurrency0);
        (reserve0AtGenesis, reserve1AtGenesis) = IvpAMMHook(address(vpammKey.hooks)).reserves(vpammKey.toId());

        // One fixed sender: a random one per call is an uncached archive read each time on
        // the fork. See ssAMMInvariantTest.setUp.
        targetSender(makeAddr("invariantSender"));
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](8);
        selectors[0] = vpAMMOutsiderHandler.swap.selector;
        selectors[1] = vpAMMOutsiderHandler.addLiquidity.selector;
        selectors[2] = vpAMMOutsiderHandler.donate.selector;
        selectors[3] = vpAMMOutsiderHandler.hookDeposit.selector;
        selectors[4] = vpAMMOutsiderHandler.hookWithdraw.selector;
        selectors[5] = vpAMMOutsiderHandler.initializeSecondPool.selector;
        selectors[6] = vpAMMOutsiderHandler.swapFakeKey.selector;
        selectors[7] = vpAMMOutsiderHandler.giveClaims.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @notice No outsider operation ever reached the pool.
    function invariant_noOutsiderReachesThevpAMM() public view {
        assertFalse(handler.ghost_reachedThePool(), "an outsider operation went through the door");
    }

    /// @notice And `navL()` reads what it read at genesis, whatever the outsider tried.
    function invariant_outsidersNeverMoveNavL() public view {
        assertEq(metaVifi.navL(), navAtGenesis, "an outsider moved navL()");
    }

    /// @notice The pool's ledger, its price and the core's `xR` read what they read at genesis, and the hook's
    /// claims still cover each leg, however many claims an outsider gave the hook.
    function invariant_outsidersNeverMoveTheLedgerOrThePrice() public view {
        (uint256 r0, uint256 r1) = IvpAMMHook(address(vpammKey.hooks)).reserves(vpammKey.toId());
        assertEq(r0, reserve0AtGenesis, "an outsider moved reserve0");
        assertEq(r1, reserve1AtGenesis, "an outsider moved reserve1");
        assertEq(VpammReads.rho(vpammKey, ftIsCurrency0), rhoAtGenesis, "an outsider moved the spot price");
        assertEq(metaVifi.currency(id).xR, xRAtGenesis, "an outsider moved xR");
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        assertGe(pm.balanceOf(address(vpammKey.hooks), vpammKey.currency0.toId()), r0, "claims of currency0 short");
        assertGe(pm.balanceOf(address(vpammKey.hooks), vpammKey.currency1.toId()), r1, "claims of currency1 short");
    }
}
