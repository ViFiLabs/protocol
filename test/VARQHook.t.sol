// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Vm} from "@forge-std/Vm.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {LockHolder} from "./LockHolder.sol";
import {
    CoreCaller,
    PoolManagerInterloper,
    PoolManagerLaterLock,
    PoolManagerPayee,
    RecipientSyncProbe,
    TestSwapper
} from "./TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {IHookLogic} from "src/interfaces/IHookLogic.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {ModifyLiquidityParams} from "v4-core/src/types/PoolOperation.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {VARQExactIOBase} from "./VARQExactIO.t.sol";
import {PrepaySwapper} from "test/utils/PrepaySwapper.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev A later VARQ logic: the same storage, one more answer
contract VARQHookV2 is VARQHook {
    constructor(address core) VARQHook(core) {}

    function version() external pure returns (uint256) {
        return 2;
    }
}

/// @notice The VARQ pool (D107): one `VARQHook` per currency, opened fee 0 and liquidity-free at
/// genesis, whose `beforeSwap` runs `MetaVifi.expansion` or `contraction` and returns the delta.
contract VARQHookTest is ForkFixture {
    using PoolIdLibrary for PoolKey;

    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;

    /// @dev `sqrt(1) * 2^96`, a valid opening price for a key the test builds by hand.
    uint160 internal constant SQRT_PRICE_1_1 = 79228162514264337593543950336;

    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    VARQHook internal varqHook;
    TestSwapper internal swapper;
    CoreCaller internal direct;
    bytes32 internal id;
    address internal alice = makeAddr("alice");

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
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        varqHook = _deployVARQHookFor(metaVifi);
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
                varqHook: address(varqHook),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );

        swapper = new TestSwapper(Addresses.POOL_MANAGER, address(metaVifi));
        direct = new CoreCaller(Addresses.POOL_MANAGER, address(metaVifi));
        fundUSDC(address(swapper), 1_000_000e6);
        fundUSDC(address(direct), 1_000_000e6);
    }

    function _ft() internal view returns (IERC20) {
        return IERC20(address(metaVifi.currency(id).ft));
    }

    function _usdc(address who) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(who);
    }

    /// @dev v4 re-throws a reverting hook inside `WrappedError`, so the inner selector is named.
    function _wrapped(bytes4 hookSelector, bytes memory inner) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(varqHook),
            hookSelector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Swaps                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice USDC in through the VARQ pool delivers exactly what `expansion` quotes for the
    /// same input, and the hook keeps nothing.
    function test_swap_usdcForFtExactInThroughThePool() public {
        uint256 usdcIn = 1_000e6;
        uint256 snap = vm.snapshotState();
        uint256 quoted = direct.expand(id, -int256(usdcIn), alice);
        vm.revertToState(snap);

        uint256 before = _usdc(address(swapper));
        uint256 ftOut = swapper.expand(id, -int256(usdcIn), alice);

        assertGt(ftOut, 0, "not vacuous");
        assertEq(ftOut, quoted, "the pool delivers the core's quote");
        assertEq(_ft().balanceOf(alice), ftOut, "the recipient got the FT");
        assertEq(before - _usdc(address(swapper)), usdcIn, "the swapper paid exactly the input");
        assertEq(_usdc(address(varqHook)), 0, "the hook holds no USDC");
        assertEq(_ft().balanceOf(address(varqHook)), 0, "the hook holds no FT");
    }

    /// @notice Both directions report the swap's real amounts through OpenZeppelin's `HookSwap`,
    /// ordered by currency and naming the swapper, since the PoolManager's own `Swap` event reports
    /// the pool's zero-amount swap for a hook-priced pool. Each amount is signed as `IHookEvents`
    /// defines it: positive for the input leg, negative for the output leg. The fee fields are
    /// zero: γ is charged inside expansion and contraction, not as a hook LP fee.
    function test_swap_emitsHookSwapWithTheRealAmounts() public {
        uint256 usdcIn = 1_000e6;
        vm.recordLogs();
        uint256 ftOut = swapper.expand(id, -int256(usdcIn), address(swapper));
        (int128 u, int128 f, address sender) = _hookSwap(vm.getRecordedLogs());
        assertEq(sender, address(swapper), "the swapper is named");
        assertEq(u, int128(int256(usdcIn)), "the USDC leg is the real input, positive");
        assertEq(f, -int128(int256(ftOut)), "the FT leg is the real output, negative");

        uint256 ftIn = ftOut / 2;
        vm.recordLogs();
        uint256 usdcOut = swapper.contract_(id, -int256(ftIn), alice);
        (u, f, sender) = _hookSwap(vm.getRecordedLogs());
        assertEq(sender, address(swapper), "the swapper is named");
        assertEq(u, -int128(int256(usdcOut)), "the USDC leg is the real output, negative");
        assertEq(f, int128(int256(ftIn)), "the FT leg is the real input, positive");
    }

    /// @notice Exact-out reports the same signs: the input the core charges is positive and the
    /// output the swapper asked for is negative, in both directions.
    function test_swap_exactOutEmitsHookSwapSignedByDirection() public {
        uint256 ftWanted = 1_000e18;
        uint256 usdcBefore = _usdc(address(swapper));
        vm.recordLogs();
        swapper.expand(id, int256(ftWanted), address(swapper));
        uint256 usdcCharged = usdcBefore - _usdc(address(swapper));
        (int128 u, int128 f, address sender) = _hookSwap(vm.getRecordedLogs());
        assertGt(usdcCharged, 0, "not vacuous");
        assertEq(sender, address(swapper), "the swapper is named");
        assertEq(u, int128(int256(usdcCharged)), "the USDC leg is the charge, positive");
        assertEq(f, -int128(int256(ftWanted)), "the FT leg is the requested output, negative");

        uint256 usdcWanted = 0.5e6; // 6 decimals; small enough for the FT the swapper just bought
        uint256 ftBefore = _ft().balanceOf(address(swapper));
        vm.recordLogs();
        swapper.contract_(id, int256(usdcWanted), alice);
        uint256 ftCharged = ftBefore - _ft().balanceOf(address(swapper));
        (u, f, sender) = _hookSwap(vm.getRecordedLogs());
        assertGt(ftCharged, 0, "not vacuous");
        assertEq(sender, address(swapper), "the swapper is named");
        assertEq(u, -int128(int256(usdcWanted)), "the USDC leg is the requested output, negative");
        assertEq(f, int128(int256(ftCharged)), "the FT leg is the charge, positive");
    }

    /// @dev The one `HookSwap` the VARQ hook emitted, as (USDC amount, FT amount, sender), after
    /// checking the pool id and that both fee fields are zero.
    function _hookSwap(Vm.Log[] memory logs) internal view returns (int128 usdcAmt, int128 ftAmt, address sender) {
        bytes32 topic = keccak256("HookSwap(bytes32,address,int128,int128,uint128,uint128)");
        uint256 found;
        DataTypes.Currency memory c = metaVifi.currency(id);
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(varqHook) || logs[i].topics[0] != topic) continue;
            found++;
            assertEq(logs[i].topics[1], PoolId.unwrap(c.varqKey.toId()), "the VARQ pool is named");
            sender = address(uint160(uint256(logs[i].topics[2])));
            (int128 a0, int128 a1, uint128 fee0, uint128 fee1) =
                abi.decode(logs[i].data, (int128, int128, uint128, uint128));
            assertEq(fee0, 0, "no hook LP fee");
            assertEq(fee1, 0, "no hook LP fee");
            bool usdcIs0 = V4Currency.unwrap(c.varqKey.currency0) == Addresses.USDC;
            (usdcAmt, ftAmt) = usdcIs0 ? (a0, a1) : (a1, a0);
        }
        assertEq(found, 1, "exactly one HookSwap from the VARQ hook");
    }

    /// @notice FT in through the VARQ pool pays exactly what `contraction` quotes for the same
    /// input, and the hook keeps nothing.
    function test_swap_ftForUsdcExactInThroughThePool() public {
        uint256 ftIn = swapper.expand(id, -int256(10_000e6), address(swapper)) / 2;
        uint256 snap = vm.snapshotState();
        IERC20 ft = _ft();
        vm.prank(address(swapper));
        ft.transfer(address(direct), ftIn);
        uint256 quoted = direct.contract_(id, -int256(ftIn), alice);
        vm.revertToState(snap);

        uint256 ftBefore = _ft().balanceOf(address(swapper));
        uint256 usdcOut = swapper.contract_(id, -int256(ftIn), alice);

        assertGt(usdcOut, 0, "not vacuous");
        assertEq(usdcOut, quoted, "the pool pays the core's quote");
        assertEq(_usdc(alice), usdcOut, "the recipient got the USDC");
        assertEq(ftBefore - _ft().balanceOf(address(swapper)), ftIn, "the swapper paid exactly the input");
        assertEq(_usdc(address(varqHook)), 0, "the hook holds no USDC");
        assertEq(_ft().balanceOf(address(varqHook)), 0, "the hook holds no FT");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              A direct caller paying the PoolManager        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice A direct caller that names the PoolManager as the recipient leaves a synced balance there, and
    /// the next settle in the lock claims it, whoever calls it. The caller's own settle gets the whole output
    /// of an expansion, and the PoolManager's balance is unchanged once the caller takes it back out.
    function test_expansion_toThePoolManagerIsClaimedByTheCallersSettle() public {
        (PoolManagerPayee payee,) = _payee();
        uint256 usdcBefore = _usdc(address(payee));

        uint256 ftOut = payee.run(id, true, -int256(1_000e6), PoolManagerPayee.Then.Settle, alice, address(0));

        assertGt(ftOut, 0, "not vacuous");
        assertEq(payee.credited(), int256(ftOut), "the settle credited the caller with the whole output");
        assertEq(_ft().balanceOf(alice), ftOut, "and the caller took it out");
        assertEq(usdcBefore - _usdc(address(payee)), 1_000e6, "the caller paid exactly the input");
        assertEq(_ft().balanceOf(address(varqHook)), 0, "the hook is not involved");
    }

    /// @notice The same for a contraction: the synced balance is USDC and the caller's settle claims it.
    function test_contraction_toThePoolManagerIsClaimedByTheCallersSettle() public {
        (PoolManagerPayee payee,) = _payee();
        uint256 ftIn = _fundPayeeFt(payee) / 2;
        uint256 pmUsdc = _usdc(Addresses.POOL_MANAGER);

        uint256 usdcOut = payee.run(id, false, -int256(ftIn), PoolManagerPayee.Then.Settle, alice, address(0));

        assertGt(usdcOut, 0, "not vacuous");
        assertEq(payee.credited(), int256(usdcOut), "the settle credited the caller with the whole output");
        assertEq(_usdc(alice), usdcOut, "and the caller took it out");
        assertEq(_usdc(Addresses.POOL_MANAGER), pmUsdc, "the PoolManager holds no more USDC than before");
    }

    /// @notice Another contract in the lock can claim the synced balance first: it is credited, and the
    /// caller gets nothing. This is why a direct caller must settle straight after the call.
    function test_expansion_toThePoolManagerCanBeClaimedByAnotherAccountInTheLock() public {
        (PoolManagerPayee payee, PoolManagerInterloper interloper) = _payee();
        address thief = makeAddr("thief");

        uint256 ftOut =
            payee.run(id, true, -int256(1_000e6), PoolManagerPayee.Then.Interloper, thief, address(interloper));

        assertGt(ftOut, 0, "not vacuous");
        assertEq(payee.credited(), 0, "the caller was credited nothing");
        assertEq(_ft().balanceOf(thief), ftOut, "the interloper's take received the whole output");
        assertEq(_ft().balanceOf(alice), 0, "and the caller's recipient nothing");
    }

    /// @notice A caller that never settles leaves the output in the PoolManager: nobody is credited, and the
    /// lock still closes. The same happens when the caller syncs the currency again before it settles.
    function test_expansion_toThePoolManagerStaysUnclaimedWithoutASettle() public {
        (PoolManagerPayee payee,) = _payee();

        // The control claims the output, so the PoolManager's FT afterwards is what the vpAMM leg left it.
        uint256 snap = vm.snapshotState();
        uint256 ftOut = payee.run(id, true, -int256(1_000e6), PoolManagerPayee.Then.Settle, alice, address(0));
        uint256 pmFtClaimed = _ft().balanceOf(Addresses.POOL_MANAGER);
        vm.revertToState(snap);

        payee.run(id, true, -int256(1_000e6), PoolManagerPayee.Then.Nothing, alice, address(0));
        assertEq(payee.credited(), 0, "nobody was credited");
        assertEq(_ft().balanceOf(alice), 0, "the caller received nothing");
        assertEq(_ft().balanceOf(Addresses.POOL_MANAGER), pmFtClaimed + ftOut, "the output sits in the PoolManager");
        vm.revertToState(snap);

        payee.run(id, true, -int256(1_000e6), PoolManagerPayee.Then.ResyncThenSettle, alice, address(0));
        assertEq(payee.credited(), 0, "a sync in between wipes the claim");
        assertEq(_ft().balanceOf(alice), 0, "the caller received nothing");
        assertEq(_ft().balanceOf(Addresses.POOL_MANAGER), pmFtClaimed + ftOut, "the output sits in the PoolManager");
    }

    /// @notice The contraction's USDC output is left unclaimed the same way.
    function test_contraction_toThePoolManagerStaysUnclaimedWithoutASettle() public {
        (PoolManagerPayee payee,) = _payee();
        uint256 ftIn = _fundPayeeFt(payee) / 2;
        uint256 pmUsdc = _usdc(Addresses.POOL_MANAGER);

        uint256 usdcOut = payee.run(id, false, -int256(ftIn), PoolManagerPayee.Then.Nothing, alice, address(0));

        assertEq(payee.credited(), 0, "nobody was credited");
        assertEq(_usdc(alice), 0, "the caller received nothing");
        assertEq(_usdc(Addresses.POOL_MANAGER), pmUsdc + usdcOut, "the output sits in the PoolManager");
    }

    /// @notice The PoolManager keeps its synced currency across the close of a lock, so an output a direct
    /// caller left unsettled is claimed by the first settle of a later lock in the same transaction.
    function test_expansion_toThePoolManagerCanBeClaimedInALaterLockOfTheSameTransaction() public {
        (PoolManagerPayee payee,) = _payee();
        PoolManagerLaterLock later = new PoolManagerLaterLock(Addresses.POOL_MANAGER);
        address thief = makeAddr("thief");

        uint256 paid = later.run(payee, id, -int256(1_000e6), V4Currency.wrap(address(_ft())), thief);

        assertGt(paid, 0, "a later lock claimed the output");
        assertEq(_ft().balanceOf(thief), paid, "and its settler holds it");
        assertEq(payee.credited(), 0, "the caller was credited nothing");
    }

    /// @notice A recipient other than the PoolManager leaves nothing synced: the core only syncs for the
    /// PoolManager, so a direct caller's own pending sync is never overwritten by a payout.
    function test_payout_toAnotherRecipientLeavesNothingSynced() public {
        RecipientSyncProbe probe = new RecipientSyncProbe(Addresses.POOL_MANAGER, address(metaVifi));
        fundUSDC(address(probe), 1_000_000e6);

        uint256 ftOut = probe.run(id, true, -int256(1_000e6), alice);
        assertGt(ftOut, 0, "not vacuous");
        assertEq(_ft().balanceOf(alice), ftOut, "the recipient got the FT");
        assertEq(probe.syncedAfter(), address(0), "an expansion payout leaves nothing synced");

        // The probe holds no FT yet: it buys through the pool, then sells half of it.
        swapper.expand(id, -int256(10_000e6), address(probe));
        uint256 ftIn = _ft().balanceOf(address(probe)) / 2;
        uint256 usdcOut = probe.run(id, false, -int256(ftIn), alice);
        assertGt(usdcOut, 0, "not vacuous");
        assertEq(_usdc(alice), usdcOut, "the recipient got the USDC");
        assertEq(probe.syncedAfter(), address(0), "a contraction payout leaves nothing synced");
    }

    function _payee() internal returns (PoolManagerPayee payee, PoolManagerInterloper interloper) {
        payee = new PoolManagerPayee(Addresses.POOL_MANAGER, address(metaVifi));
        interloper = new PoolManagerInterloper(Addresses.POOL_MANAGER);
        fundUSDC(address(payee), 1_000_000e6);
    }

    /// @dev Buys FT for the payee through the pool and returns how much it holds.
    function _fundPayeeFt(PoolManagerPayee payee) internal returns (uint256) {
        swapper.expand(id, -int256(10_000e6), address(payee));
        return _ft().balanceOf(address(payee));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Liquidity and binding                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Nobody can put tick liquidity in the VARQ pool: the hook prices every swap.
    function test_addLiquidity_reverts() public {
        LockHolder holder = new LockHolder(IPoolManager(Addresses.POOL_MANAGER));
        PoolKey memory key = metaVifi.currency(id).varqKey;
        vm.expectRevert(
            _wrapped(
                IHooks.beforeAddLiquidity.selector, abi.encodeWithSelector(Errors.VARQ__LiquidityNotAllowed.selector)
            )
        );
        holder.run(
            Addresses.POOL_MANAGER,
            abi.encodeCall(
                IPoolManager.modifyLiquidity,
                (key, ModifyLiquidityParams({tickLower: -10, tickUpper: 10, liquidityDelta: 1e18, salt: 0}), "")
            )
        );
    }

    /// @notice Genesis binds the hook to the registered key and the currency id; a second key
    /// naming the same hook is refused.
    function test_initialize_bindsOnceAndRefusesARivalKey() public {
        DataTypes.Currency memory c = metaVifi.currency(id);
        assertEq(
            PoolId.unwrap(varqHook.poolKey().toId()), PoolId.unwrap(c.varqKey.toId()), "the hook's key is the entry's"
        );
        assertEq(varqHook.currencyId(), id, "the hook is bound to the currency");
        assertEq(address(c.varqKey.hooks), address(varqHook), "the entry names the hook");
        assertEq(c.varqKey.fee, 0, "fee 0");

        PoolKey memory rival = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: 0,
            tickSpacing: 1,
            hooks: IHooks(address(varqHook))
        });
        vm.expectRevert(
            _wrapped(IHooks.beforeInitialize.selector, abi.encodeWithSelector(Errors.VARQ__AlreadyInitialized.selector))
        );
        vm.prank(address(factory));
        IPoolManager(Addresses.POOL_MANAGER).initialize(rival, SQRT_PRICE_1_1);
    }

    /// @notice Only the core's bound factory may initialize a key naming the hook, so a stranger
    /// cannot take a mined hook before the factory opens its pool.
    function test_initialize_refusesAnyoneButTheFactory() public {
        varqHook = _deployVARQHookFor(metaVifi);
        PoolKey memory key = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: 0,
            tickSpacing: 1,
            hooks: IHooks(address(varqHook))
        });
        vm.expectRevert(
            _wrapped(IHooks.beforeInitialize.selector, abi.encodeWithSelector(Errors.VARQ__NotFactory.selector))
        );
        IPoolManager(Addresses.POOL_MANAGER).initialize(key, SQRT_PRICE_1_1);
    }

    /// @notice An unbound hook refuses a key with no USDC leg, and one that charges a pool fee.
    function test_initialize_refusesAKeyWithoutUsdcOrWithAFee() public {
        varqHook = _deployVARQHookFor(metaVifi);
        address other = address(metaVifi.currency(id).ft);
        (address lo, address hi) = other < Addresses.CNGN ? (other, Addresses.CNGN) : (Addresses.CNGN, other);
        PoolKey memory noUsdc = PoolKey({
            currency0: V4Currency.wrap(lo),
            currency1: V4Currency.wrap(hi),
            fee: 0,
            tickSpacing: 1,
            hooks: IHooks(address(varqHook))
        });
        vm.expectRevert(
            _wrapped(IHooks.beforeInitialize.selector, abi.encodeWithSelector(Errors.VARQ__KeyNotVARQ.selector))
        );
        vm.prank(address(factory));
        IPoolManager(Addresses.POOL_MANAGER).initialize(noUsdc, SQRT_PRICE_1_1);

        PoolKey memory feeBearing = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(varqHook))
        });
        vm.expectRevert(
            _wrapped(IHooks.beforeInitialize.selector, abi.encodeWithSelector(Errors.VARQ__KeyNotVARQ.selector))
        );
        vm.prank(address(factory));
        IPoolManager(Addresses.POOL_MANAGER).initialize(feeBearing, SQRT_PRICE_1_1);
    }

    /// @notice The hook is a proxy of the factory's VARQ beacon, runs the beacon's logic, and reads the core
    /// and its USDC from that logic.
    function test_proxy_runsTheBeaconsLogicForTheBeaconsCore() public {
        HookBeacon beacon = HookBeacon(factory.varqBeacon());
        VARQHook fresh = _deployVARQHookFor(metaVifi);
        (DataTypes.UpgradeKind kind, address core, address logic) = fresh.upgradeId();

        assertEq(uint256(kind), uint256(DataTypes.UpgradeKind.VARQHook), "the VARQ kind");
        assertEq(core, address(metaVifi), "the core");
        assertEq(logic, beacon.implementation(), "the beacon's logic");
        assertTrue(beacon.isProxy(address(fresh)), "listed by the beacon");
        assertEq(address(fresh.metaVifi()), address(metaVifi), "naming the core");
        assertEq(address(fresh.usdc()), Addresses.USDC, "and the core's USDC");
        assertEq(fresh.currencyId(), bytes32(0), "and bound to no currency yet");
    }

    function test_initialize_runsOnceOnAProxyAndNeverOnTheLogic() public {
        address logic = HookBeacon(factory.varqBeacon()).implementation();

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        varqHook.initialize("");
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        VARQHook(logic).initialize("");
    }

    /// @notice A VARQ hook has no parameters: initialize reads no config, so a proxy asked for with one is a hook
    /// like any other, at its own address.
    function test_initialize_readsNoConfig() public {
        HookBeacon beacon = HookBeacon(factory.varqBeacon());
        bytes[2] memory configs = [bytes(hex"00"), abi.encodeCall(IHookLogic.initialize, (""))];
        for (uint256 i = 0; i < configs.length; i++) {
            // The beacon checks the address bits before it creates, so the salt is mined for this config.
            bytes32 initCodeHash = Deploy.hookProxyInitCodeHash(address(beacon), configs[i]);
            uint256 salt;
            while (
                uint160(vm.computeCreate2Address(bytes32(salt), initCodeHash, address(beacon))) & Hooks.ALL_HOOK_MASK
                    != Deploy.VARQ_HOOK_FLAGS
            ) salt++;

            VARQHook fresh = VARQHook(beacon.deploy(bytes32(salt), configs[i]));

            assertEq(fresh.currencyId(), bytes32(0), "bound to no currency");
            assertEq(address(fresh.metaVifi()), address(metaVifi), "it runs the beacon's logic");
            vm.expectRevert(Initializable.InvalidInitialization.selector);
            fresh.initialize("");
        }
    }

    /// @notice An upgrade of the beacon changes the code of a live hook and keeps its pool key and currency,
    /// and the pool still swaps.
    function test_upgrade_keepsTheHooksKeyAndCurrency() public {
        HookBeacon beacon = HookBeacon(factory.varqBeacon());
        address next = address(uint160(uint256(keccak256("varq v2")) << 14) | Deploy.VARQ_HOOK_FLAGS);
        deployCodeTo("test/VARQHook.t.sol:VARQHookV2", abi.encode(address(metaVifi)), next);
        bytes32 key = PoolId.unwrap(varqHook.poolKey().toId());

        beacon.upgradeTo(next);

        assertEq(VARQHookV2(address(varqHook)).version(), 2, "the proxy runs the new logic");
        assertEq(PoolId.unwrap(varqHook.poolKey().toId()), key, "the key is kept");
        assertEq(varqHook.currencyId(), id, "the currency is kept");
        assertGt(swapper.expand(id, -int256(1_000e6), alice), 0, "and the pool swaps");
    }

    /// @notice `bind` is the core's bound factory's, and once.
    function test_bind_isTheFactorysAndOnlyOnce() public {
        VARQHook fresh = _deployVARQHookFor(metaVifi);
        vm.expectRevert(Errors.VARQ__NotFactory.selector);
        fresh.bind(id);

        vm.startPrank(address(factory));
        fresh.bind(id);
        vm.expectRevert(Errors.VARQ__AlreadyBound.selector);
        fresh.bind(id);
        vm.stopPrank();
        assertEq(fresh.currencyId(), id, "the first binding stands");
    }

    /// @notice A proxy that a currency uses serves no other: the mine passes over it and the deploy refuses its
    /// salt.
    function test_varqHook_refusesAProxyThatIsBound() public {
        HookBeacon beacon = HookBeacon(factory.varqBeacon());
        (, uint256 salt) = Deploy.mineVARQHook(beacon, 0);
        VARQHook hook = Deploy.varqHook(beacon, bytes32(salt));
        vm.prank(address(factory));
        hook.bind(id);

        (, uint256 next) = Deploy.mineVARQHook(beacon, salt);
        assertGt(next, salt, "the bound proxy is passed over");

        vm.expectRevert(bytes("hook already bound"));
        Deploy.varqHook(beacon, bytes32(salt));
    }

    /// @notice Only the core may ask the hook to pay: the callback takes from the PoolManager.
    function test_varqCallback_refusesAnyoneButTheCore() public {
        vm.expectRevert(Errors.VARQ__NotMetaVifi.selector);
        varqHook.varqCallback(id, Addresses.USDC, 1e6, "");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Factory                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A `CurrencyParams` for a second currency that names `varqHook`, everything else valid.
    function _paramsWith(address varqHook) internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: "TKN",
            rwaFiat: Addresses.CNGN,
            rateSource: _gateFor("TKN"),
            issuer: issuer,
            provision: PROVISION / 10,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: varqHook,
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /// @notice The factory takes a VARQ hook only from the VARQ beacon's own list: an ssAMM proxy, with
    /// other permission bits, is not on it.
    function test_createCurrency_refusesAnSsammHookAsTheVARQHook() public {
        address wrong = address(_deployHookFor(SSAMM_A));
        ViFiFactory.CurrencyParams memory p = _paramsWith(wrong);
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__HookNotProxy.selector, wrong));
        _admit(p);
    }

    /// @notice A beacon of anyone's, with this core, kind, bits and logic, builds hooks that look the same and
    /// are not the factory's: its owner could give them other code later.
    function test_createCurrency_refusesAProxyOfAnotherVARQBeacon() public {
        address logic = HookBeacon(factory.varqBeacon()).implementation();
        HookBeacon rival = Deploy.varqHookBeacon(address(metaVifi), logic);
        (, uint256 salt) = Deploy.mineVARQHook(rival, 0);
        address foreign = address(Deploy.varqHook(rival, bytes32(salt)));
        ViFiFactory.CurrencyParams memory p = _paramsWith(foreign);
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__HookNotProxy.selector, foreign));
        _admit(p);
    }

    /// @notice A proxy of the factory's own beacon that someone else built runs the same logic, but the beacon
    /// did not list it, and its creator could have seeded its storage with anything.
    function test_createCurrency_refusesALookAlikeProxyOfTheVARQBeacon() public {
        address beacon = factory.varqBeacon();
        address lookAlike = address(uint160(uint256(keccak256("look-alike proxy")) << 14) | Deploy.VARQ_HOOK_FLAGS);
        deployCodeTo(
            "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol:BeaconProxy",
            abi.encode(beacon, abi.encodeCall(IHookLogic.initialize, (""))),
            lookAlike
        );
        assertEq(address(VARQHook(lookAlike).metaVifi()), address(metaVifi), "it names the core");
        ViFiFactory.CurrencyParams memory p = _paramsWith(lookAlike);
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__HookNotProxy.selector, lookAlike));
        _admit(p);
    }

    /// @notice A hook that already serves a currency cannot open a second one.
    function test_createCurrency_refusesAVARQHookAlreadyBoundToACurrency() public {
        ViFiFactory.CurrencyParams memory p = _paramsWith(address(varqHook));
        vm.expectRevert(
            _wrapped(IHooks.beforeInitialize.selector, abi.encodeWithSelector(Errors.VARQ__AlreadyInitialized.selector))
        );
        _admit(p);
    }
}

/// @notice The VARQ hook's swap paths under bounded fuzz, in both directions, exact-in and exact-out. Each swap runs
/// twice from the same state: once straight against the core's own doors and once through the VARQ pool. The pool
/// must serve exactly what the core serves, and refuse with the core's own error exactly when the core refuses.
/// Whatever is served leaves the hook with no balance, no claim and no open delta, the PoolManager's USDC where it
/// was, and the core's books identical to the direct call's.
contract VARQHookFuzzTest is VARQExactIOBase {
    using CurrencyLibrary for V4Currency;
    using PoolIdLibrary for PoolKey;

    /// @dev The largest exact-in USDC the fuzz draws, USDC 6 dp: one billion dollars. A swap of this size is served
    uint256 internal constant MAX_USDC_IN = 1e15;
    /// @dev The largest exact-out FT the fuzz draws, WAD. A swap of this size is served and costs under the USDC both
    /// routers hold
    uint256 internal constant MAX_FT_OUT = 1e30;
    /// @dev The largest exact-out USDC the fuzz draws, USDC 6 dp
    uint256 internal constant MAX_USDC_OUT = 50_000e6;
    /// @dev The USDC each router holds: past the dearest swap the fuzz draws plus the refund slack
    uint256 internal constant ROUTER_USDC = 4e15;
    /// @dev The USDC spent on the FT a contraction sells
    uint256 internal constant STOCK_USDC = 100_000e6;
    bytes32 internal constant HOOK_SWAP_TOPIC = keccak256("HookSwap(bytes32,address,int128,int128,uint128,uint128)");

    PrepaySwapper internal router;
    address internal sink = makeAddr("sink");
    /// @dev The currency the swap under comparison trades
    bytes32 internal currentId;

    /// @dev What the core did with one swap run directly against it
    struct Direct {
        bool served;
        bytes reason;
        uint256 amountIn;
        uint256 amountOut;
        bytes32 books;
    }

    function setUp() public override {
        super.setUp();
        router = new PrepaySwapper(IPoolManager(Addresses.POOL_MANAGER));
        fundUSDC(address(router), ROUTER_USDC);
        fundUSDC(address(caller), ROUTER_USDC);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Fuzz                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice USDC in, exact-in: any input up to the largest the fuzz draws is served at the core's quote
    function test_fuzz_swap_usdcInExactIn(uint256 usdcIn, bool fee) public {
        bool served = _swapAndCompare(_pick(fee), true, -int256(bound(usdcIn, 1, MAX_USDC_IN)), 0);
        assertTrue(served, "not vacuous: every exact-in USDC buy in range is served");
    }

    /// @notice USDC in, exact-out: any FT target up to the largest the fuzz draws is delivered exactly, with the
    /// unused part of the router's maximum input refunded
    function test_fuzz_swap_usdcInExactOut(uint256 want, uint256 slack, bool fee) public {
        bool served = _swapAndCompare(_pick(fee), true, int256(bound(want, 1, MAX_FT_OUT)), slack);
        assertTrue(served, "not vacuous: every exact-out FT buy in range is served");
    }

    /// @notice FT in, exact-in: any input up to what the router holds is served at the core's quote or refused with
    /// the core's own error
    function test_fuzz_swap_ftInExactIn(uint256 ftIn, bool fee) public {
        bytes32 cid = _pick(fee);
        uint256 held = _stockFt(cid);
        _swapAndCompare(cid, false, -int256(bound(ftIn, 1, held)), 0);
    }

    /// @notice FT in, exact-out: any USDC target up to the largest the fuzz draws is delivered exactly at the core's
    /// price or refused with the core's own error
    function test_fuzz_swap_ftInExactOut(uint256 usdcOut, uint256 slack, bool fee) public {
        bytes32 cid = _pick(fee);
        _stockFt(cid);
        _swapAndCompare(cid, false, int256(bound(usdcOut, 1, MAX_USDC_OUT)), slack);
    }

    /// @notice A swap's price limit and hook data change nothing, whatever they hold: the hook zeroes the swap amount,
    /// so v4 never checks the limit, and the hook reads no data
    function test_fuzz_swap_ignoresThePriceLimitAndTheHookData(
        uint160 limit,
        bytes calldata hookData,
        uint256 size,
        bool expanding
    ) public {
        uint256 held = _stockFt(id);
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 input = expanding ? bound(size, 1, 100_000e6) : bound(size, 1, held);
        PrepaySwapper.Swap memory plain = _params(c, expanding, -int256(input), input);
        PrepaySwapper.Swap memory custom = _params(c, expanding, -int256(input), input);
        custom.sqrtPriceLimitX96 = limit;
        custom.hookData = hookData;

        uint256 snap = vm.snapshotState();
        (uint256 paid, uint256 received) = router.swap(plain);
        bytes32 books = _books(id);
        vm.revertToState(snap);

        (uint256 paidCustom, uint256 receivedCustom) = router.swap(custom);
        assertEq(paidCustom, paid, "the limit and the data change the input");
        assertEq(receivedCustom, received, "the limit and the data change the output");
        assertEq(_books(id), books, "the limit and the data change the books");
        assertGt(paid, 0, "not vacuous: the swap was served");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Edges: 0, 1, dust, max                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice A swap of nothing is refused by the PoolManager before the hook runs, in both directions
    function test_swap_zeroAmountIsRefusedByThePoolManager() public {
        _stockFt(id);
        DataTypes.Currency memory c = metaVifi.currency(id);
        vm.expectRevert(IPoolManager.SwapAmountCannotBeZero.selector);
        router.swap(_params(c, true, 0, 0));
        vm.expectRevert(IPoolManager.SwapAmountCannotBeZero.selector);
        router.swap(_params(c, false, 0, 0));
    }

    /// @notice The one amount the core cannot represent is refused with the core's own error, wrapped as v4 wraps a
    /// reverting hook, in both directions
    function test_swap_int256MinIsRefusedWithTheCoresError() public {
        _stockFt(id);
        DataTypes.Currency memory c = metaVifi.currency(id);
        bytes memory wrapped = _wrapped(c, abi.encodeWithSelector(Errors.Core__AmountSpecifiedOutOfRange.selector));
        vm.expectRevert(wrapped);
        router.swap(_params(c, true, type(int256).min, 1e6));
        vm.expectRevert(wrapped);
        router.swap(_params(c, false, type(int256).min, 1e6));
    }

    /// @notice One raw unit of USDC in is served, with and without a fee: it pays the whole unit, and at a fee it
    /// delivers no FT
    function test_swap_oneRawUnitOfUsdcIn() public {
        for (uint256 i = 0; i < 2; i++) {
            bytes32 cid = _pick(i == 1);
            assertTrue(_swapAndCompare(cid, true, -1, 0), "served");
        }
        uint256 snap = vm.snapshotState();
        (, uint256 out) = caller.expandIO(idFee, -1, alice);
        vm.revertToState(snap);
        assertEq(out, 0, "at a fee one raw unit buys no FT");
    }

    /// @notice One wei of FT out, exact-out, is delivered exactly
    function test_swap_oneWeiOfFtOut() public {
        for (uint256 i = 0; i < 2; i++) {
            assertTrue(_swapAndCompare(_pick(i == 1), true, 1, 0), "served");
        }
    }

    /// @notice FT dust in, exact-in, is served and pays the whole input for no USDC: the unused FT stays in the core
    function test_swap_ftDustInPaysTheWholeInput() public {
        for (uint256 i = 0; i < 2; i++) {
            bytes32 cid = _pick(i == 1);
            _stockFt(cid);
            assertTrue(_swapAndCompare(cid, false, -1, 0), "one wei served");
            assertTrue(_swapAndCompare(cid, false, -1e12, 0), "a microtoken served");
            uint256 snap = vm.snapshotState();
            (uint256 ftIn, uint256 usdcOut) = caller.contractIO(cid, -1e12, alice);
            vm.revertToState(snap);
            assertEq(ftIn, 1e12, "the whole input is charged");
            assertEq(usdcOut, 0, "and buys nothing");
        }
    }

    /// @notice One raw unit of USDC out, exact-out, is delivered exactly
    function test_swap_oneRawUnitOfUsdcOut() public {
        for (uint256 i = 0; i < 2; i++) {
            bytes32 cid = _pick(i == 1);
            _stockFt(cid);
            assertTrue(_swapAndCompare(cid, false, 1, 0), "served");
        }
    }

    /// @notice The largest amounts the fuzz draws are served: a billion dollars in, and a trillion-trillion FT out
    function test_swap_atTheLargestAmounts() public {
        for (uint256 i = 0; i < 2; i++) {
            bytes32 cid = _pick(i == 1);
            assertTrue(_swapAndCompare(cid, true, -int256(MAX_USDC_IN), 0), "the largest exact-in");
            assertTrue(_swapAndCompare(cid, true, int256(MAX_FT_OUT), 0), "the largest exact-out");
        }
    }

    /// @notice A router that settles an exact-out USDC input after the swap draws only on the USDC the PoolManager
    /// already holds, so a buy dearer than that is refused by the hook's take, while the same buy with its maximum
    /// settled first is served
    function test_swap_inputSettledAfterTheSwapNeedsThePoolManagerToHoldIt() public {
        uint256 want = MAX_FT_OUT;
        assertGt(
            _usdcCost(id, want),
            _usdc(Addresses.POOL_MANAGER),
            "not vacuous: the buy costs more than the PoolManager holds"
        );

        try swapper.expand(id, int256(want), address(swapper)) {
            fail("the buy settled after the swap should be refused");
        } catch (bytes memory reason) {
            assertEq(bytes4(reason), CustomRevert.WrappedError.selector, "refused as a hook failure");
            (address target, bytes4 selector,,) = abi.decode(_arguments(reason), (address, bytes4, bytes, bytes));
            assertEq(target, address(metaVifi.currency(id).varqKey.hooks), "by the VARQ hook");
            assertEq(selector, IHooks.beforeSwap.selector, "in its beforeSwap");
        }
        assertTrue(_swapAndCompare(id, true, int256(want), 0), "settled first, the same buy is served");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Buys FT into the direct caller, then splits it evenly with the router, so both can sell the same
    /// amounts. Returns what each holds
    function _stockFt(bytes32 cid) internal returns (uint256 held) {
        caller.expand(cid, -int256(STOCK_USDC), address(caller));
        IERC20 ft = _ft(cid);
        uint256 total = ft.balanceOf(address(caller));
        vm.startPrank(address(caller));
        ft.transfer(address(router), total / 2);
        ft.transfer(sink, total - 2 * (total / 2));
        vm.stopPrank();
        held = total / 2;
    }

    /// @dev The USDC a direct exact-out expansion of `want` FT charges, state restored
    function _usdcCost(bytes32 cid, uint256 want) internal returns (uint256 cost) {
        uint256 snap = vm.snapshotState();
        (cost,) = caller.expandIO(cid, int256(want), alice);
        vm.revertToState(snap);
    }

    function directSwap(bytes32 cid, bool expanding, int256 amountSpecified) external returns (uint256, uint256) {
        return expanding ? caller.expandIO(cid, amountSpecified, alice) : caller.contractIO(cid, amountSpecified, alice);
    }

    function poolSwap(PrepaySwapper.Swap calldata s) external returns (uint256, uint256) {
        return router.swap(s);
    }

    function _params(DataTypes.Currency memory c, bool expanding, int256 amountSpecified, uint256 maxIn)
        internal
        view
        returns (PrepaySwapper.Swap memory)
    {
        return PrepaySwapper.Swap({
            key: c.varqKey,
            tokenIn: expanding ? Addresses.USDC : address(c.ft),
            tokenOut: expanding ? address(c.ft) : Addresses.USDC,
            amountSpecified: amountSpecified,
            maxIn: maxIn,
            recipient: alice,
            sqrtPriceLimitX96: 0,
            hookData: ""
        });
    }

    /// @dev v4's wrapping of a hook that reverts in beforeSwap, around the core's own revert data
    function _wrapped(DataTypes.Currency memory c, bytes memory inner) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(c.varqKey.hooks),
            IHooks.beforeSwap.selector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    /// @dev Everything the swap may have moved that is not the swapper's: the currency's entry, both token supplies,
    /// the core's and the PoolManager's balances of USDC, FT and RT
    function _books(bytes32 cid) internal view returns (bytes32) {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        address core = address(metaVifi);
        address pm = Addresses.POOL_MANAGER;
        return keccak256(
            abi.encode(
                c,
                c.ft.totalSupply(),
                c.rt.totalSupply(),
                _usdc(core),
                c.ft.balanceOf(core),
                c.rt.balanceOf(core),
                _usdc(pm),
                c.ft.balanceOf(pm),
                c.rt.balanceOf(pm)
            )
        );
    }

    /// @dev Runs one swap directly against the core, state restored, and one through the VARQ pool, and compares
    /// them. Returns whether the swap was served; a swap both refuse is compared by the core's error alone
    function _swapAndCompare(bytes32 cid, bool expanding, int256 amountSpecified, uint256 slackSeed)
        internal
        returns (bool served)
    {
        currentId = cid;
        DataTypes.Currency memory c = metaVifi.currency(cid);
        uint256 snap = vm.snapshotState();

        Direct memory d;
        try this.directSwap(cid, expanding, amountSpecified) returns (uint256 amountIn, uint256 amountOut) {
            (d.served, d.amountIn, d.amountOut, d.books) = (true, amountIn, amountOut, _books(cid));
        } catch (bytes memory reason) {
            d.reason = reason;
        }
        vm.revertToState(snap);

        address tokenIn = expanding ? Addresses.USDC : address(c.ft);
        uint256 maxIn = IERC20(tokenIn).balanceOf(address(router));
        if (amountSpecified < 0) {
            maxIn = uint256(-amountSpecified);
        } else if (d.served) {
            maxIn = Math.min(maxIn, d.amountIn + (slackSeed % (d.amountIn + 1)));
        }

        vm.recordLogs();
        if (d.served) _comparePool(c, expanding, amountSpecified, maxIn, d);
        else _compareRefusal(c, expanding, amountSpecified, maxIn, d.reason);
        return d.served;
    }

    function _comparePool(
        DataTypes.Currency memory c,
        bool expanding,
        int256 amountSpecified,
        uint256 maxIn,
        Direct memory d
    ) internal {
        IERC20 tokenIn = IERC20(expanding ? Addresses.USDC : address(c.ft));
        IERC20 tokenOut = IERC20(expanding ? address(c.ft) : Addresses.USDC);
        uint256 routerBefore = tokenIn.balanceOf(address(router));
        uint256 outBefore = tokenOut.balanceOf(alice);

        (uint256 paid, uint256 received) = this.poolSwap(_params(c, expanding, amountSpecified, maxIn));

        // The pool serves exactly what the core serves, and the documented exactness holds on the core's side
        assertEq(paid, d.amountIn, "the swapper pays what the core charges");
        assertEq(received, d.amountOut, "the swapper receives what the core pays");
        if (amountSpecified < 0) assertEq(paid, uint256(-amountSpecified), "exact-in spends the whole input");
        else assertEq(received, uint256(amountSpecified), "exact-out delivers exactly the target");
        assertEq(tokenOut.balanceOf(alice) - outBefore, received, "the recipient got the output");
        assertEq(routerBefore - tokenIn.balanceOf(address(router)), paid, "the unused part of the maximum came back");

        // The core's books, the PoolManager's USDC included, are what the direct call left
        assertEq(_books(currentId), d.books, "the core's books are the direct call's");
        _assertHookHoldsNothing(c);
        _assertHookSwap(c, expanding, d);
    }

    function _compareRefusal(
        DataTypes.Currency memory c,
        bool expanding,
        int256 amountSpecified,
        uint256 maxIn,
        bytes memory coreReason
    ) internal {
        bytes32 before_ = _books(currentId);
        try this.poolSwap(_params(c, expanding, amountSpecified, maxIn)) {
            fail("the pool served a swap the core refuses");
        } catch (bytes memory reason) {
            assertEq(reason, _wrapped(c, coreReason), "the pool refuses with the core's own error, wrapped by v4");
        }
        assertEq(_books(currentId), before_, "a refused swap moves nothing");
    }

    /// @dev The hook held nothing in the middle of the swap, and holds no token and no claim after it
    function _assertHookHoldsNothing(DataTypes.Currency memory c) internal view {
        PrepaySwapper.Reading memory r = router.reading();
        assertEq(r.hookDeltaIn, 0, "no open input delta on the hook");
        assertEq(r.hookDeltaOut, 0, "no open output delta on the hook");
        assertEq(r.hookBalanceIn, 0, "the hook holds no input token mid-swap");
        assertEq(r.hookBalanceOut, 0, "the hook holds no output token mid-swap");
        assertEq(r.synced, address(0), "nothing is left synced");

        address hook = address(c.varqKey.hooks);
        assertEq(_usdc(hook), 0, "the hook ends with no USDC");
        assertEq(c.ft.balanceOf(hook), 0, "the hook ends with no FT");
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        assertEq(pm.balanceOf(hook, V4Currency.wrap(Addresses.USDC).toId()), 0, "the hook holds no USDC claim");
        assertEq(pm.balanceOf(hook, V4Currency.wrap(address(c.ft)).toId()), 0, "the hook holds no FT claim");
    }

    /// @dev The one `HookSwap` the pool's swap emitted names the router and reports the swap's real amounts, signed by
    /// leg: positive for the input and negative for the output, ordered by the pool's currencies
    function _assertHookSwap(DataTypes.Currency memory c, bool expanding, Direct memory d) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        address hook = address(c.varqKey.hooks);
        uint256 found;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != hook || logs[i].topics.length == 0 || logs[i].topics[0] != HOOK_SWAP_TOPIC) {
                continue;
            }
            found++;
            assertEq(logs[i].topics[1], PoolId.unwrap(c.varqKey.toId()), "the VARQ pool is named");
            assertEq(address(uint160(uint256(logs[i].topics[2]))), address(router), "the router is named");
            (int128 a0, int128 a1, uint128 fee0, uint128 fee1) =
                abi.decode(logs[i].data, (int128, int128, uint128, uint128));
            assertEq(fee0 | fee1, 0, "no hook fee");
            bool inputIs0 = V4Currency.unwrap(c.varqKey.currency0) == (expanding ? Addresses.USDC : address(c.ft));
            (int128 inLeg, int128 outLeg) = inputIs0 ? (a0, a1) : (a1, a0);
            assertEq(inLeg, int128(int256(d.amountIn)), "the input leg is the real input, positive");
            assertEq(outLeg, -int128(int256(d.amountOut)), "the output leg is the real output, negative");
        }
        assertEq(found, 1, "exactly one HookSwap from the VARQ hook");
    }

    /// @dev The revert data's arguments, without its four-byte selector
    function _arguments(bytes memory revertData) internal pure returns (bytes memory args) {
        args = new bytes(revertData.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = revertData[i + 4];
        }
    }
}
