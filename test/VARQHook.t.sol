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
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {ModifyLiquidityParams} from "v4-core/src/types/PoolOperation.sol";
import {Errors} from "src/utils/Errors.sol";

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

    /// @notice The broadcast route `ProposeCurrencyAdmission` runs: mine against the canonical CREATE2
    /// proxy, then deploy through the real proxy on the fork, and land on the mined address.
    function test_hookDeploysThroughTheCanonicalCreate2Proxy() public {
        (address mined, uint256 salt) =
            Deploy.mineVARQHook(Addresses.CREATE2_PROXY, Addresses.POOL_MANAGER, address(metaVifi), Addresses.USDC, 0);
        VARQHook fresh =
            Deploy.varqHookViaProxy(Addresses.POOL_MANAGER, address(metaVifi), Addresses.USDC, bytes32(salt));
        assertEq(address(fresh), mined, "at the mined address");
        assertEq(address(fresh.metaVifi()), address(metaVifi), "naming the core it was mined for");
        assertEq(address(fresh.usdc()), Addresses.USDC, "and the USDC");
        assertEq(fresh.currencyId(), bytes32(0), "and bound to no currency yet");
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

    /// @notice Only the core may ask the hook to pay: the callback takes from the PoolManager.
    function test_varqCallback_refusesAnyoneButTheCore() public {
        vm.expectRevert(Errors.VARQ__NotMetaVifi.selector);
        varqHook.varqCallback(id, Addresses.USDC, 1e6, "");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Factory                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The factory reads the VARQ hook's permission bits off its address, as v4 will.
    function test_createCurrency_refusesAVARQHookWithTheWrongBits() public {
        address wrong = address(_deployHookFor(SSAMM_A));
        uint160 expected = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
                | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
        ViFiFactory.CurrencyParams memory p = ViFiFactory.CurrencyParams({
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
            varqHook: wrong,
            vpammFee: 0,
            vpammTickSpacing: 60
        });
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Factory__HookPermissionsMismatch.selector, wrong, uint160(wrong) & Hooks.ALL_HOOK_MASK, expected
            )
        );
        _admit(p);
    }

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

    /// @dev A `VARQHook` with the right bits, mined for `metaVifi_` and `usdc_`.
    function _foreignVARQHook(address metaVifi_, address usdc_) internal returns (address hook_) {
        (address mined, uint256 salt) =
            Deploy.mineVARQHook(address(this), Addresses.POOL_MANAGER, metaVifi_, usdc_, hookSalt);
        hookSalt = salt + 1;
        hook_ = address(Deploy.varqHook(Addresses.POOL_MANAGER, metaVifi_, usdc_, bytes32(salt)));
        assertEq(hook_, mined, "the foreign hook deployed at the mined salt");
    }

    /// @notice The factory refuses a VARQ hook built for another core, whose swaps would run
    /// against that core's books.
    function test_createCurrency_refusesAVARQHookBuiltForAnotherCore() public {
        address otherCore = makeAddr("otherCore");
        address foreign = _foreignVARQHook(otherCore, Addresses.USDC);
        assertEq(address(VARQHook(foreign).metaVifi()), otherCore, "not vacuous: it names the other core");
        ViFiFactory.CurrencyParams memory p = _paramsWith(foreign);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Factory__VARQHookMetaVifiMismatch.selector, foreign, otherCore, address(metaVifi)
            )
        );
        _admit(p);
    }

    /// @notice The factory refuses a VARQ hook built for another USDC, which would read every swap
    /// as a contraction and never find its pool's dollar leg.
    function test_createCurrency_refusesAVARQHookBuiltForAnotherUsdc() public {
        address otherUsdc = makeAddr("otherUsdc");
        address foreign = _foreignVARQHook(address(metaVifi), otherUsdc);
        assertEq(address(VARQHook(foreign).usdc()), otherUsdc, "not vacuous: it names the other USDC");
        ViFiFactory.CurrencyParams memory p = _paramsWith(foreign);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Factory__VARQHookUsdcMismatch.selector, foreign, otherUsdc, Addresses.USDC)
        );
        _admit(p);
    }
}
