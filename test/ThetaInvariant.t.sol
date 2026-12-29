// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";
import {ssAMMSlots} from "test/utils/ssAMMSlots.sol";

using CoreStateLib for MetaVifi;

/// @dev A keeper that admits a currency and stops before the seed, so the core can be read in the state the
/// Issuer's seed deposit closes inside the same lock: registered, with an empty ssAMM pool and no genesis
/// invariant yet
contract UnseededKeeper is IUnlockCallback {
    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable meta;
    ViFiFactory internal immutable factory;

    bytes32 public id;
    uint256 public thetaBeforeSeed;
    uint256 public genesisBeforeSeed;
    bool public pendingBeforeSeed;
    DataTypes.ThetaOutcome public doorBeforeSeed;

    constructor(IPoolManager poolManager_, MetaVifi meta_, ViFiFactory factory_) {
        poolManager = poolManager_;
        meta = meta_;
        factory = factory_;
    }

    function register(ViFiFactory.CurrencyParams calldata p) external {
        poolManager.unlock(abi.encode(p));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager));
        ViFiFactory.CurrencyParams memory p = abi.decode(data, (ViFiFactory.CurrencyParams));
        id = factory.createCurrency(p);
        thetaBeforeSeed = meta.theta(id);
        genesisBeforeSeed = meta.genesisDOf(id);
        pendingBeforeSeed = meta.terminationPending();
        (doorBeforeSeed,) = meta.enforceTermination(id);
        return "";
    }
}

/// @notice Theta as the ssAMM pool's invariant D over its D at genesis, against a real core and hook: the genesis
/// reading, what a swap, a withdrawal and a deposit do to it, the empty and the unsettled pool, the genesis value
/// kept for good, and a read that never reverts
/// @dev One currency on a Base fork with a one-day withdrawal cooldown. Theta is also recomputed here from the
/// hook's own reserves with `ssAMMMath.d`, so the core is checked against the maths and not against itself
contract ThetaInvariantTest is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;

    /// @dev The most a swap raises theta here, WAD: one part in 1e8 of the genesis invariant. The pool rounds
    /// every swap in its own favour, so theta only rises; the measured maximum in this suite is 6.3e9
    uint256 internal constant SWAP_THETA_RISE = 1e10;

    MetaVifi internal meta;
    TestSwapper internal router;
    ssAMMHook internal hook;
    bytes32 internal id;
    address internal trader = makeAddr("thetaTrader");
    address internal guarantorB = makeAddr("guarantorB");

    function setUp() public override {
        super.setUp();
        hookTau = 1 days;
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        uint256 float_ = 2 * PROVISION;
        fundUSDC(lp, float_);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), float_);
        meta.putFloat(float_);
        vm.stopPrank();

        id = _admit(_params("NGN", _gateFor("NGN"), _deployHookFor(SSAMM_A)));
        hook = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
    }

    function _params(string memory name, address gate, ssAMMHook h)
        internal
        returns (ViFiFactory.CurrencyParams memory)
    {
        return ViFiFactory.CurrencyParams({
            currencyName: name,
            rwaFiat: Addresses.CNGN,
            rateSource: gate,
            issuer: issuer,
            provision: PROVISION,
            premium: PREMIUM,
            buffer: 0.5e18,
            gamma: GAMMA_20BPS,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(h),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /*  helpers  */

    /// @dev D over the hook's own reserves at WAD, solved by the library directly: the reference theta is read from
    function _dNow() internal view returns (uint256) {
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        return ssAMMMath.d(r0 * s0, r1 * s1, SSAMM_A);
    }

    function _thetaFromTheMaths() internal view returns (uint256) {
        return Math.mulDiv(_dNow(), 1e18, meta.genesisDOf(id));
    }

    function _swapIn(uint256 usd) internal returns (uint256 fiat) {
        fundUSDC(trader, usd);
        vm.startPrank(trader);
        IERC20(Addresses.USDC).approve(address(router), usd);
        fiat = router.usdcToFiat(id, usd, 0, trader);
        vm.stopPrank();
    }

    function _swapBack(uint256 fiat) internal {
        vm.startPrank(trader);
        IERC20(Addresses.CNGN).approve(address(router), fiat);
        router.fiatToUsdc(id, fiat, 0, trader);
        vm.stopPrank();
    }

    /// @dev The Issuer asks to withdraw `bps` of its shares and takes them after the cooldown
    function _issuerWithdraws(uint256 bps) internal returns (uint256 ftOut, uint256 fiatOut) {
        uint256 shares = hook.shares(issuer) * bps / 10_000;
        vm.prank(issuer);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);
        vm.prank(issuer);
        (ftOut, fiatOut) = keeper.removeLiquidity(id, 0, 0);
    }

    /// @dev A second Guarantor deposits `bps` of the pool's reserves on both legs
    function _guarantorBDeposits(uint256 bps) internal returns (uint256 shares) {
        (uint256 ftAmount, uint256 fiatAmount) = _shareOfPool(bps);
        return _depositB(ftAmount, fiatAmount);
    }

    /// @dev `bps` of the pool's reserves, as (FT, rwaFiat)
    function _shareOfPool(uint256 bps) internal view returns (uint256 ftAmount, uint256 fiatAmount) {
        (uint256 r0, uint256 r1) = hook.reserves();
        bool ftIs0 = V4Currency.unwrap(meta.currency(id).ssammKey.currency0) == address(meta.currency(id).ft);
        ftAmount = (ftIs0 ? r0 : r1) * bps / 10_000;
        fiatAmount = (ftIs0 ? r1 : r0) * bps / 10_000;
    }

    function _depositB(uint256 ftAmount, uint256 fiatAmount) internal returns (uint256 shares) {
        deal(address(meta.currency(id).ft), guarantorB, ftAmount);
        fundCNGN(guarantorB, fiatAmount);
        vm.startPrank(guarantorB);
        IERC20(address(meta.currency(id).ft)).approve(address(keeper), ftAmount);
        IERC20(Addresses.CNGN).approve(address(keeper), fiatAmount);
        shares = keeper.addLiquidity(id, ftAmount, fiatAmount, 1);
        vm.stopPrank();
    }

    /*  storage  */

    /// @notice The genesis invariants are appended after every earlier slot of the core, so no earlier slot moves,
    /// and the mapping holds the value the getter reads
    function test_layout_genesisDOfIsAppendedAfterEveryEarlierSlot() public view {
        string memory json = vm.readFile("out/MetaVifi.sol/MetaVifi.json");
        uint256 clock =
            vm.parseUint(vm.parseJsonString(json, ".storageLayout.storage[?(@.label=='thetaClockOf')].slot"));
        uint256 depth = vm.parseUint(vm.parseJsonString(json, ".storageLayout.storage[?(@.label=='depthNextAt')].slot"));
        uint256 genesis =
            vm.parseUint(vm.parseJsonString(json, ".storageLayout.storage[?(@.label=='genesisDOf')].slot"));
        assertEq(clock, 37, "the theta clock slot stays");
        assertEq(depth, 38, "the depth cooldown slot stays");
        assertEq(genesis, depth + 1, "the genesis invariants follow the last earlier slot");
        assertEq(
            uint256(vm.load(address(meta), keccak256(abi.encode(id, genesis)))),
            meta.genesisDOf(id),
            "and the slot holds the seed's invariant"
        );
    }

    /*  gas  */

    /// @notice The vault's gate reads theta once for each live currency, on every deposit, mint, strike and
    /// `maxDeposit`. This is the cost of one read of the new theta, and of the gate over one live currency
    function test_gas_terminationPendingOverOneLiveCurrency() public {
        meta.terminationPending();
        vm.snapshotGasLastCall("terminationPending, one live currency");
        meta.theta(id);
        vm.snapshotGasLastCall("theta read");
    }

    /*  the genesis reading  */

    /// @notice The seed records the pool's invariant, and theta reads exactly one against it
    function test_theta_atGenesisIsExactlyOneAndGenesisDIsTheSeedInvariant() public view {
        assertGt(meta.genesisDOf(id), 0, "the seed recorded a genesis invariant");
        assertEq(meta.genesisDOf(id), _dNow(), "and it is the pool's own invariant, solved independently");
        assertEq(meta.theta(id), 1e18, "theta at genesis is one, exactly");
        assertEq(meta.thetaBreachedAtOf(id), 0, "with no breach on record");
    }

    /// @notice Before the seed lands, in the lock that admits the currency, theta reads over every floor and
    /// the door reports sound, so nothing divides by a zero genesis invariant
    function test_theta_beforeTheSeedReadsSoundAndTheDoorDoesNotDivideByZero() public {
        MetaVifi metaVifi = _deployGovernedCore(RR_MAX);
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        UnseededKeeper bare = new UnseededKeeper(IPoolManager(Addresses.POOL_MANAGER), metaVifi, factory);
        metaVifi.setKeeper(address(bare));
        metaVifi.setVault(lp);
        fundUSDC(lp, 2 * PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), 2 * PROVISION);
        metaVifi.putFloat(2 * PROVISION);
        vm.stopPrank();

        ViFiFactory.CurrencyParams memory p =
            _params("GHS", _gateFor("GHS"), _deployHookFor(address(metaVifi), SSAMM_A, hookTau));
        p.varqHook = address(_deployVARQHookFor(metaVifi));
        bare.register(p);

        bytes32 ghs = bare.id();
        assertEq(metaVifi.genesisDOf(ghs), 0, "no genesis invariant before the seed");
        assertEq(bare.genesisBeforeSeed(), 0);
        assertEq(bare.thetaBeforeSeed(), type(uint256).max, "theta reads over every floor");
        assertFalse(bare.pendingBeforeSeed(), "the vault's gate is open");
        assertEq(uint256(bare.doorBeforeSeed()), uint256(DataTypes.ThetaOutcome.Sound), "the door reports sound");
        assertEq(metaVifi.thetaBreachedAtOf(ghs), 0, "and no clock started");
    }

    /// @notice A swap leaves theta within the rounding it leaves in the pool: never lower beyond the solver's
    /// last wei, and higher by at most one part in 1e8 of the genesis invariant per swap
    /// @dev The pool rounds every swap in its own favour, so D only rises. The size of the rise is the solver's
    /// accuracy, which falls as the pool skews: the first swaps here move theta by about 2e4 WAD (2e-14), and
    /// the swap that takes the pool to about 13:1 moves it by 6.3e9 (6.3e-9)
    function test_theta_aSwapLeavesItWithinRounding() public {
        uint256 steps = 5;
        uint256 fiatBack;
        for (uint256 i = 0; i < steps; i++) {
            uint256 before = meta.theta(id);
            fiatBack += _swapIn(PROVISION / 40);
            uint256 afterIn = meta.theta(id);
            assertGe(afterIn + 2, before, "a swap does not lower theta beyond the solver's last wei");
            assertLe(afterIn, before + SWAP_THETA_RISE, "and raises it by no more than one part in 1e8");
        }
        assertEq(meta.theta(id), _thetaFromTheMaths(), "the core reads what the maths says");
        // And back the other way, the whole way.
        _swapBack(fiatBack);
        assertGe(meta.theta(id) + 2 * steps, 1e18, "the round trip leaves theta at one or above");
        assertLe(meta.theta(id), 1e18 + 2 * steps * SWAP_THETA_RISE, "within the rise of its swaps");
        assertEq(meta.thetaBreachedAtOf(id), 0, "and no breach was ever opened");
    }

    /// @notice A swap that drains most of the rwaFiat leg, which took theta under the floor when theta divided by
    /// the circulating fiat, leaves theta over one and the clock untouched
    function test_theta_aDrainingSwapDoesNotBreach() public {
        uint256 spent;
        // Spend until the rwaFiat leg is down to a tenth of what it was.
        (uint256 r0Start, uint256 r1Start) = hook.reserves();
        bool ftIs0 = V4Currency.unwrap(meta.currency(id).ssammKey.currency0) == address(meta.currency(id).ft);
        uint256 rwaStart = ftIs0 ? r1Start : r0Start;
        for (uint256 i = 0; i < 400; i++) {
            (uint256 a, uint256 b) = hook.reserves();
            if ((ftIs0 ? b : a) * 10 <= rwaStart) break;
            _swapIn(PROVISION / 200);
            spent += PROVISION / 200;
        }
        assertGt(spent, 0, "not vacuous: the loop traded");
        (uint256 e0, uint256 e1) = hook.reserves();
        assertLe((ftIs0 ? e1 : e0) * 10, rwaStart, "not vacuous: the rwaFiat leg is a tenth of its seed or less");
        assertGe(meta.theta(id) + 1e3, 1e18, "yet theta stays at one");
        assertEq(meta.thetaBreachedAtOf(id), 0, "and no breach is on record");
        assertFalse(meta.terminationPending(), "and the vault's gate is open");
    }

    /*  withdrawals and deposits  */

    /// @notice A pro-rata withdrawal lowers theta by the share it takes: both legs leave in proportion, so the
    /// invariant falls by that share up to the rounding of each leg's payout
    function test_theta_aProRataWithdrawalLowersItByTheWithdrawnShare() public {
        uint256 supply = hook.totalShares() + hook.totalPending();
        uint256 shares = hook.shares(issuer) * 4_000 / 10_000;
        _issuerWithdraws(4_000);
        uint256 expected = 1e18 * (supply - shares) / supply;
        assertApproxEqRel(meta.theta(id), expected, 1e9, "theta fell by the withdrawn share");
        assertEq(meta.theta(id), _thetaFromTheMaths(), "and the core reads what the maths says");
        assertEq(meta.thetaBreachedAtOf(id), 0, "a 60% book is over the 10% floor");
    }

    /// @notice A deposit raises theta above one in proportion, and the genesis value stays where it was
    function test_theta_aDepositRaisesItAndLeavesTheGenesisValue() public {
        uint256 d0 = meta.genesisDOf(id);
        _guarantorBDeposits(5_000);
        assertApproxEqRel(meta.theta(id), 1.5e18, 1e9, "half a book more reads one and a half");
        assertEq(meta.genesisDOf(id), d0, "the genesis invariant did not move");
        assertEq(meta.theta(id), _thetaFromTheMaths());
    }

    /// @notice A Guarantor withdrawal that crosses the floor is allowed: the withdrawal lands, the clock starts
    /// at it, and the close is not due before a full grace window
    function test_theta_aWithdrawalThatCrossesTheFloorIsAllowedAndStartsTheClock() public {
        _issuerWithdraws(9_500);
        assertLt(meta.theta(id), THETA_MIN, "theta is under the floor");
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        assertEq(breachedAt, vm.getBlockTimestamp(), "the clock started at the withdrawal");
        assertTrue(meta.terminationPending(), "and the vault's gate is shut");

        vm.warp(breachedAt + GRACE_WINDOW - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the window");
    }

    /// @notice A backfill inside the grace window makes the close not due
    function test_theta_aBackfillInsideTheGraceWindowCuresTheBreach() public {
        (uint256 ftOut, uint256 fiatOut) = _issuerWithdraws(9_500);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        vm.warp(breachedAt + GRACE_WINDOW - 1 days);

        vm.startPrank(issuer);
        IERC20(address(meta.currency(id).ft)).approve(address(keeper), ftOut);
        IERC20(Addresses.CNGN).approve(address(keeper), fiatOut);
        keeper.addLiquidity(id, ftOut, fiatOut, 1);
        vm.stopPrank();
        assertGe(meta.theta(id), THETA_MIN, "the backfill lifted theta over the floor");

        vm.warp(breachedAt + GRACE_WINDOW + 1 days);
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertTrue(outcome != DataTypes.ThetaOutcome.Closed, "a backfill inside the window made the close not due");
        assertFalse(meta.currency(id).terminated);
    }

    /*  the empty, the thin and the unsettled pool  */

    /// @notice The Issuer takes every share out and the pool is swept: the pool is empty, theta reads zero with no
    /// panic, and the clock has started
    function test_theta_anEmptyPoolReadsZero() public {
        _issuerWithdraws(10_000);
        assertLt(meta.theta(id), THETA_MIN, "the thin pool left by the exit reads under the floor");

        keeper.sweepssAMM(id);
        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0 + r1, 0, "not vacuous: the pool is empty");
        assertEq(meta.theta(id), 0, "an empty pool reads zero");
        assertGt(meta.thetaBreachedAtOf(id), 0, "and the breach is on record");
    }

    /// @notice A pool that is swept and seeded again reads against the genesis value it first recorded
    function test_theta_theGenesisValueIsNeverOverwritten() public {
        uint256 d0 = meta.genesisDOf(id);
        _guarantorBDeposits(2_000);
        assertEq(meta.genesisDOf(id), d0, "a later deposit keeps it");

        (uint256 ftOut, uint256 fiatOut) = _issuerWithdraws(10_000);
        // B stays; the Issuer is out. B takes its book out too, then the pool is swept and seeded again.
        uint256 sharesB = hook.shares(guarantorB);
        vm.prank(guarantorB);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, sharesB);
        vm.warp(unlockAt);
        vm.prank(guarantorB);
        keeper.removeLiquidity(id, 0, 0);
        keeper.sweepssAMM(id);
        assertEq(meta.theta(id), 0, "the pool is empty");
        assertEq(meta.genesisDOf(id), d0, "the empty pool keeps it");

        vm.startPrank(issuer);
        IERC20(address(meta.currency(id).ft)).approve(address(keeper), ftOut / 2);
        IERC20(Addresses.CNGN).approve(address(keeper), fiatOut / 2);
        keeper.addLiquidity(id, ftOut / 2, fiatOut / 2, 1);
        vm.stopPrank();
        assertEq(meta.genesisDOf(id), d0, "a second seed does not overwrite it");
        assertApproxEqRel(meta.theta(id), 0.5e18, 1e9, "theta reads against the first seed");
    }

    /// @notice A full exit is cured the only way it can be: the hook refuses a deposit into the thin pool the exit
    /// leaves, so the pool is swept and seeded again inside the grace window. The seed lifts theta over the floor
    /// against the genesis value the first seed recorded, and the close is not due
    function test_theta_aFullExitIsCuredBySweepingAndSeedingAgainInsideTheWindow() public {
        (uint256 ftOut, uint256 fiatOut) = _issuerWithdraws(10_000);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        assertGt(breachedAt, 0, "the exit opened the breach");

        vm.startPrank(issuer);
        IERC20(address(meta.currency(id).ft)).approve(address(keeper), ftOut);
        IERC20(Addresses.CNGN).approve(address(keeper), fiatOut);
        vm.expectRevert(Errors.ssAMMMath__DidNotConverge.selector);
        keeper.addLiquidity(id, ftOut, fiatOut, 1);
        vm.stopPrank();

        vm.warp(breachedAt + GRACE_WINDOW - 1 days);
        keeper.sweepssAMM(id);
        vm.prank(issuer);
        keeper.addLiquidity(id, ftOut, fiatOut, 1);
        assertApproxEqRel(meta.theta(id), 1e18, 1e9, "the seed brought theta back to about one");
        assertGe(meta.theta(id), THETA_MIN, "over the floor");

        vm.warp(breachedAt + GRACE_WINDOW + 1 days);
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertTrue(outcome != DataTypes.ThetaOutcome.Closed, "the close is not due");
        assertFalse(meta.currency(id).terminated);
    }

    /// @notice The thin pool a full exit leaves, before any sweep, reads without a revert, near zero and under the
    /// floor, and the exit opens the breach. Its key order does not settle and its reverse order does, so the
    /// read is the dust's own invariant, not zero and not the sum of the dust
    function test_theta_theDustPoolAFullExitLeavesReadsNearZeroAndOpensTheBreach() public {
        _issuerWithdraws(10_000);
        (uint256 r0, uint256 r1) = hook.reserves();
        assertGt(r0, 0, "the locked row keeps a reserve on one leg");
        assertGt(r1, 0, "and on the other");
        (uint256 s0, uint256 s1) = hook.wadScales();
        (bool keyOk,) = ssAMMMath.tryD(r0 * s0, r1 * s1, SSAMM_A);
        (bool reverseOk, uint256 dReverse) = ssAMMMath.tryD(r1 * s1, r0 * s0, SSAMM_A);
        assertFalse(keyOk, "not vacuous: the dust does not settle in key order");
        assertTrue(reverseOk, "and settles in reverse order");

        uint256 theta = meta.theta(id);
        assertEq(theta, Math.mulDiv(dReverse, 1e18, meta.genesisDOf(id)), "theta reads the dust's own invariant");
        assertGt(theta, 0, "not zero");
        assertLt(theta, 1e6, "and a part in 1e12 of the genesis invariant at most");
        assertLt(theta, THETA_MIN, "so the book is gone");
        assertEq(meta.thetaBreachedAtOf(id), vm.getBlockTimestamp(), "the exit opened the breach at the withdrawal");
        assertTrue(meta.terminationPending(), "and the vault's gate is shut");
    }

    /// @notice A pool the key order cannot settle but the reverse order can, here a skew of a billion to one, reads
    /// its true invariant and blocks nothing: a swap, a deposit, a withdrawal and the door all go through. The
    /// skew is stored in the hook for the read alone; the actions run on the pool's own books, with the hook
    /// answering that invariant
    function test_theta_aPoolOnlyTheReverseOrderSettlesReadsItsInvariantAndBlocksNothing() public {
        (uint256 s0, uint256 s1) = hook.wadScales();
        uint256 r0 = 1e9 * 1e18 / s0;
        uint256 r1 = 1e18 / s1;
        (bool keyOk,) = ssAMMMath.tryD(r0 * s0, r1 * s1, SSAMM_A);
        (bool reverseOk, uint256 dReverse) = ssAMMMath.tryD(r1 * s1, r0 * s0, SSAMM_A);
        assertFalse(keyOk, "not vacuous: the key order cannot settle this skew at the pool's amplification");
        assertTrue(reverseOk, "and the reverse order can");
        (uint256 depositFt, uint256 depositFiat) = _shareOfPool(100);
        (uint256 book0, uint256 book1) = hook.reserves();
        ssAMMSlots.storeReserves(hook, uint128(r0), uint128(r1));

        uint256 expected = Math.mulDiv(dReverse, 1e18, meta.genesisDOf(id));
        assertGt(expected, THETA_MIN, "not vacuous: the pool is over the floor");
        assertEq(meta.theta(id), expected, "the read is the reverse order's invariant, not zero");
        ssAMMSlots.storeReserves(hook, uint128(book0), uint128(book1));
        vm.mockCall(address(hook), abi.encodeWithSelector(ssAMMHook.invariantD.selector), abi.encode(dReverse));
        _swapIn(PROVISION / 100);
        _depositB(depositFt, depositFiat);
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Sound), "the door finds it sound");
        assertFalse(meta.terminationPending(), "and the gate is open");

        vm.clearMockedCalls();
        _issuerWithdraws(1_000);
        assertEq(meta.thetaBreachedAtOf(id), 0, "a tenth of the book gone leaves no breach");
    }

    /// @notice Whatever reserves the hook holds, the core's reads never revert, and theta is the library's read of
    /// them: an empty or one-sided pool reads zero, any other the first order that settles or else the sum
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 512
    function test_fuzz_theta_neverRevertsWhateverThePoolReports(uint128 r0, uint128 r1) public {
        ssAMMSlots.storeReserves(hook, r0, r1);

        uint256 theta = meta.theta(id);
        meta.terminationPending();
        keeper.enforceTermination(id);
        if (r0 == 0 || r1 == 0) assertEq(theta, 0, "an empty or one-sided pool reads zero");

        (uint256 s0, uint256 s1) = hook.wadScales();
        uint256 dRead = ssAMMMath.readD(uint256(r0) * s0, uint256(r1) * s1, SSAMM_A);
        assertEq(theta, Math.mulDiv(dRead, 1e18, meta.genesisDOf(id)), "theta is the read of the reserves");
    }
}
