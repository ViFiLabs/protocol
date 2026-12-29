// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {SsammSwapper} from "test/SsammSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Errors} from "src/utils/Errors.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice A swap-only drain of the ssAMM no longer takes a currency toward termination, and the breach
/// clock follows only what lowers the pool's invariant: a Guarantor withdrawal. These tests replace the ones
/// that pinned the opposite, when theta was the rwaFiat reserve over the vFiat in circulation and a VARQ
/// expansion followed by an ssAMM sale of the vFiat took theta under its floor with the attacker holding nothing
/// @dev A swap the hook would price but whose stored state theta cannot solve is refused, so no swap, of any
/// size and either kind, reads theta as zero
/// @dev Runs on a Base fork at a fee rate of 20 bps and the 10% floor, with one currency and a one-day
/// withdrawal cooldown. The drain is sized by the loop, not by a constant: it stops when the rwaFiat leg is down
/// to 5% of what the Issuer seeded, which is where the old rule found theta under its 5% floor
contract ThetaSwapDrainTest is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;

    /// @dev One drain step spends a 200th of the provision
    uint256 internal constant DRAIN_STEPS = 200;
    uint256 internal constant MAX_STEPS = 400;

    /// @dev The test's own clock. Under via-IR a read of `block.timestamp` inside one test call can be
    /// folded to its first value, so every warp goes through `_warpBy` and every time read uses `clock`
    uint256 internal clock;
    uint256 internal blk;

    MetaVifi internal meta;
    TestSwapper internal router;
    ssAMMHook internal hook;
    bytes32 internal id;
    address internal attacker = makeAddr("drainAttacker");

    function setUp() public override {
        super.setUp();
        hookTau = 1 days;
        address rateSource = _gateFor("NGN");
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

        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA_20BPS,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60,
                thetaMin: THETA_MIN
            })
        );
        clock = block.timestamp;
        blk = block.number;
        assertGe(meta.theta(id), THETA_MIN, "setup: theta starts above the floor");
        assertEq(meta.thetaBreachedAtOf(id), 0, "setup: no breach is on record");
    }

    /// @notice A VARQ expansion followed by an ssAMM sale of the vFiat, repeated until the rwaFiat leg is down to
    /// 5% of its seed, leaves theta at one and opens no breach record. The attacker ends up holding rwaFiat only
    function test_drain_expansionThenSsammSaleLeavesThetaAtOne() public {
        uint256 rwaSeed = _rwaLeg();
        (uint256 spent, uint256 fiat) = _drain();

        assertGt(spent, 0, "the drain spent something");
        assertLe(_rwaLeg() * 20, rwaSeed, "not vacuous: the rwaFiat leg is down to 5% of its seed or less");
        assertGe(meta.theta(id) + 1e3, 1e18, "theta did not fall");
        assertEq(meta.thetaBreachedAtOf(id), 0, "no breach record was opened");
        assertFalse(meta.terminationPending(), "and the vault's gate is open");
        assertEq(IERC20(Addresses.CNGN).balanceOf(attacker), fiat, "the attacker holds the rwaFiat the ssAMM paid");
        assertEq(IERC20(address(meta.currency(id).ft)).balanceOf(attacker), 0, "the attacker holds no vFiat");
    }

    /// @notice The expansion alone moves nothing: the same USDC expanded and held as vFiat leaves theta exactly
    /// where it was
    function test_expansion_heldAsVFiatLeavesThetaUnmoved() public {
        uint256 before = meta.theta(id);
        _expand(PROVISION * 10);

        assertEq(meta.theta(id), before, "a VARQ expansion moves no theta");
        assertEq(meta.thetaBreachedAtOf(id), 0, "and opens no breach record");
    }

    /// @notice After a full drain the door finds nothing to close, a window and more later
    function test_enforceTermination_neverClosesAfterASwapDrain() public {
        _drain();

        (DataTypes.ThetaOutcome sameBlock,) = keeper.enforceTermination(id);
        assertEq(uint256(sameBlock), uint256(DataTypes.ThetaOutcome.Sound), "sound in the block of the drain");

        _warpBy(2 * GRACE_WINDOW);
        (DataTypes.ThetaOutcome later,) = keeper.enforceTermination(id);
        assertEq(uint256(later), uint256(DataTypes.ThetaOutcome.Sound), "sound two grace windows later");
        assertFalse(meta.currency(id).terminated, "an outsider's drain closed nothing");
        assertFalse(meta.terminationPending(), "and the gate never shut");
    }

    /// @notice The Guardian pause tolls the breach clock of a Guarantor's withdrawal. Five of the seven days run,
    /// a seven-day pause stops the door and the clock, and the close comes two days after the pause ends and not
    /// before
    function test_enforceTermination_guardianPauseTollsTheClockOfAWithdrawal() public {
        _withdrawMostOfTheBook();
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        assertEq(breachedAt, clock, "the withdrawal opened the record");

        _warpBy(5 days);
        meta.pause(false, id, 7 days);
        uint256 pausedUntil = clock + 7 days;

        _warpBy(1 days);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyPaused.selector, id, pausedUntil));
        keeper.enforceTermination(id);

        // Past a plain grace window from the breach, and still no close: the paused days do not count
        _warpBy(pausedUntil - clock);
        assertGt(clock, breachedAt + GRACE_WINDOW, "the grace window from the breach has passed");
        (DataTypes.ThetaOutcome atPauseEnd,) = keeper.enforceTermination(id);
        assertEq(uint256(atPauseEnd), uint256(DataTypes.ThetaOutcome.Curing), "the pause end does not close it");

        _warpBy(2 days - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the remaining time");
        assertFalse(meta.currency(id).terminated, "not closed one second short");

        _warpBy(1);
        (DataTypes.ThetaOutcome due,) = keeper.enforceTermination(id);
        assertEq(uint256(due), uint256(DataTypes.ThetaOutcome.Closed), "closed after the pause and the remaining time");
        assertTrue(meta.currency(id).terminated);
    }

    /// @notice A cure moves the close out. Five days into a withdrawal's breach a backfill lifts theta over the
    /// floor and the Guarantor asks to withdraw again. When that matured, a day later, the second withdrawal
    /// starts a new stretch below on the saved record, which the day above ran down by half a day. The close
    /// lands two days and twelve hours after that second withdrawal, which is after the first deadline
    function test_enforceTermination_aCureMovesTheCloseOut() public {
        (uint256 ftOut, uint256 fiatOut) = _withdrawMostOfTheBook();
        uint256 firstDue = clock + GRACE_WINDOW;

        _warpBy(5 days);
        _backfillAndRequestAgain(ftOut, fiatOut);
        assertGe(meta.theta(id), THETA_MIN, "the backfill lifted theta over the floor");

        _warpBy(1 days);
        vm.prank(issuer);
        keeper.removeLiquidity(id, 0, 0);
        assertLt(meta.theta(id), THETA_MIN, "the second withdrawal put theta under the floor again");
        uint256 closeAt = clock + 2 days + 12 hours;
        assertGt(closeAt, firstDue, "the close is later than the first deadline");

        _warpBy(firstDue - clock);
        (DataTypes.ThetaOutcome atFirstDue,) = keeper.enforceTermination(id);
        assertEq(uint256(atFirstDue), uint256(DataTypes.ThetaOutcome.Curing), "the first deadline closes nothing");
        assertFalse(meta.currency(id).terminated, "the cured currency stands at the first deadline");

        _warpBy(closeAt - 1 - clock);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the moved close");
        assertFalse(meta.currency(id).terminated, "not closed one second short");

        _warpBy(1);
        (DataTypes.ThetaOutcome due,) = keeper.enforceTermination(id);
        assertEq(uint256(due), uint256(DataTypes.ThetaOutcome.Closed), "closed when the saved record runs out");
        assertTrue(meta.currency(id).terminated);
    }

    /// @notice An outsider pays about seven times the pool's rwaFiat leg for all but a thousandth of its vFiat. The
    /// hook priced that swap, and the state it stores settles in the order the swap checked it and not in the
    /// order theta reads: the swap is refused, so theta never reads zero and no breach opens
    function test_swap_thatLeavesAStateThetaCannotSolveIsRefused() public {
        SsammSwapper swapper = new SsammSwapper(meta);
        fundCNGN(address(swapper), 200_000_000e6);
        (uint256 r0, uint256 r1) = hook.reserves();

        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(hook),
                IHooks.beforeSwap.selector,
                abi.encodeWithSelector(Errors.ssAMMMath__DidNotConverge.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        swapper.swapExact(id, true, true, 13_996_507_837_450_545_015_010_880);

        (uint256 e0, uint256 e1) = hook.reserves();
        assertEq(e0, r0, "the pool did not move");
        assertEq(e1, r1);
        assertEq(meta.theta(id), 1e18, "theta is untouched");
        assertEq(meta.thetaBreachedAtOf(id), 0, "no breach was opened");
        assertFalse(meta.terminationPending(), "and the vault's gate is open");
    }

    /// @notice The refusal costs an honest trader nothing: a tenth of the rwaFiat leg in, a tenth of the vFiat leg
    /// out, and the swap back toward balance, in both kinds, all land and leave theta where it was to a few wei
    function test_swap_ofHonestSizeAndTheSwapBackStillLand() public {
        SsammSwapper swapper = new SsammSwapper(meta);
        fundCNGN(address(swapper), 10_000_000e6);
        (uint256 r0, uint256 r1) = hook.reserves();
        bool ftIs0 = V4Currency.unwrap(meta.currency(id).ssammKey.currency0) == address(meta.currency(id).ft);
        (uint256 rwaLeg, uint256 ftLeg) = ftIs0 ? (r1, r0) : (r0, r1);

        (uint256 paidA, uint256 gotA) = swapper.swapExact(id, true, false, rwaLeg / 10);
        assertEq(paidA, rwaLeg / 10, "an exact-input swap charges what it was given");
        assertGt(gotA, 0, "and pays out");
        assertGe(meta.theta(id) + 2, 1e18, "theta did not fall beyond the last wei");

        (uint256 paidB, uint256 gotB) = swapper.swapExact(id, false, false, gotA);
        assertEq(paidB, gotA, "the swap back lands");
        assertGt(gotB, 0);
        assertGe(meta.theta(id) + 4, 1e18, "the round trip leaves theta at one or above");

        (uint256 paidC, uint256 gotC) = swapper.swapExact(id, true, true, ftLeg / 10);
        assertEq(gotC, ftLeg / 10, "an exact-output swap pays what it asked");
        assertGt(paidC, 0);
        swapper.swapExact(id, false, true, paidC / 2);
        assertGe(meta.theta(id) + 8, 1e18, "and so does its swap back");
        assertGt(meta.theta(id), 0);
        assertEq(meta.thetaBreachedAtOf(id), 0, "no breach was ever opened");
        assertFalse(meta.terminationPending(), "and the vault's gate is open");
    }

    /// @notice An outsider takes a dust Guarantor position (1 cNGN and 1 vFiat, 7e-8 of the supply), waits out the
    /// commitment lock, swaps the pool to a state the hook accepts, and takes the dust out. The pro-rata
    /// withdrawal lands on a state the pool's key order cannot settle and its reverse order can, which theta once
    /// read as zero. It reads the reverse order's invariant, at the genesis value, so no breach opens, the gate stays
    /// open and the door closes nothing a grace window later
    /// @dev The swap amount is 93,777,500,101,586 cNGN units exact-in, 6.7 times the pool's rwaFiat leg, found
    /// with an integer replica of the hook; every reserve below is the replica's prediction
    function test_withdrawal_ofADustPositionAfterAnAcceptedSwapReadsTheTrueTheta() public {
        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0, 13_996_640_806_207, "fixture: the rwaFiat leg, currency0");
        assertEq(r1, 13_996_640_806_206_510_437_480_000, "fixture: the vFiat leg");

        address dusty = makeAddr("dustGuarantor");
        DataTypes.Currency memory c = meta.currency(id);
        deal(address(c.ft), dusty, 1e18);
        fundCNGN(dusty, 1e6);
        vm.startPrank(dusty);
        IERC20(address(c.ft)).approve(address(keeper), 1e18);
        IERC20(Addresses.CNGN).approve(address(keeper), 1e6);
        uint256 dustShares = keeper.addLiquidity(id, 1e18, 1e6, 1);
        keeper.requestRemoveLiquidity(id, dustShares);
        vm.stopPrank();
        assertEq(dustShares, 2e18, "the dust position is 2e18 shares");
        _warpBy(1 days);

        SsammSwapper swapper = new SsammSwapper(meta);
        fundCNGN(address(swapper), 200_000_000e6);
        swapper.swapExact(id, true, false, 93_777_500_101_586);
        (r0, r1) = hook.reserves();
        assertEq(r0, 107_774_141_907_793, "the hook accepted the swap: the rwaFiat leg");
        assertEq(r1, 159_437_071_905_285_567_604, "and the vFiat leg");
        assertGe(meta.theta(id), 1e18, "theta still reads at least the genesis value");
        assertEq(meta.thetaBreachedAtOf(id), 0, "with no breach");

        vm.prank(dusty);
        keeper.removeLiquidity(id, 0, 0);
        (r0, r1) = hook.reserves();
        assertEq(r0, 107_774_134_207_793, "the dust withdrawal's rwaFiat leg");
        assertEq(r1, 159_437_060_514_190_895_554, "and vFiat leg");

        (uint256 s0, uint256 s1) = hook.wadScales();
        (bool keyOk,) = ssAMMMath.tryD(r0 * s0, r1 * s1, SSAMM_A);
        (bool reverseOk, uint256 dReverse) = ssAMMMath.tryD(r1 * s1, r0 * s0, SSAMM_A);
        assertFalse(keyOk, "not vacuous: the key order does not settle the pool");
        assertTrue(reverseOk, "and the reverse order does");

        assertEq(meta.theta(id), Math.mulDiv(dReverse, 1e18, meta.genesisDOf(id)), "theta reads the reverse order");
        assertGe(meta.theta(id) + 1e3, 1e18, "which is the genesis value to the solver's rounding");
        assertEq(meta.thetaBreachedAtOf(id), 0, "no breach opened");
        assertFalse(meta.terminationPending(), "the vault's gate is open");

        _warpBy(GRACE_WINDOW + 1);
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Sound), "the door finds it sound a window later");
        assertFalse(meta.currency(id).terminated, "nothing closed");
    }

    /*  helpers  */

    function _warpBy(uint256 dt) internal {
        clock += dt;
        vm.warp(clock);
        blk += 1;
        vm.roll(blk);
    }

    function _rwaLeg() internal view returns (uint256) {
        (uint256 r0, uint256 r1) = hook.reserves();
        bool ftIs0 = V4Currency.unwrap(meta.currency(id).ssammKey.currency0) == address(meta.currency(id).ft);
        return ftIs0 ? r1 : r0;
    }

    function _expand(uint256 usd) internal returns (uint256 ft) {
        fundUSDC(address(router), usd);
        ft = router.expansion(id, usd, attacker);
    }

    /// @dev One drain step: USDC in, vFiat bought by the VARQ expansion and sold into the ssAMM in one
    /// lock, rwaFiat out to the attacker
    function _drainStep(uint256 usd) internal returns (uint256 fiat) {
        fundUSDC(attacker, usd);
        vm.startPrank(attacker);
        IERC20(Addresses.USDC).approve(address(router), usd);
        fiat = router.usdcToFiat(id, usd, 0, attacker);
        vm.stopPrank();
    }

    /// @dev Steps of a 200th of the provision until the rwaFiat leg is down to 5% of its seed
    function _drain() internal returns (uint256 spent, uint256 fiat) {
        uint256 chunk = PROVISION / DRAIN_STEPS;
        uint256 rwaSeed = _rwaLeg();
        for (uint256 i = 0; i < MAX_STEPS && _rwaLeg() * 20 > rwaSeed; i++) {
            fiat += _drainStep(chunk);
            spent += chunk;
        }
    }

    /// @dev The Issuer withdraws 95% of its book through the cooldown and the clock opens at the withdrawal.
    /// The test's clock follows the warp to the unlock time
    function _withdrawMostOfTheBook() internal returns (uint256 ftOut, uint256 fiatOut) {
        (ftOut, fiatOut) = _withdrawIssuerShare(meta, id, 9_500);
        clock = vm.getBlockTimestamp();
        blk = vm.getBlockNumber();
    }

    /// @dev The Issuer puts the withdrawn tokens back and asks to withdraw the same share again
    function _backfillAndRequestAgain(uint256 ftOut, uint256 fiatOut) internal {
        vm.startPrank(issuer);
        IERC20(address(meta.currency(id).ft)).approve(address(keeper), ftOut);
        IERC20(Addresses.CNGN).approve(address(keeper), fiatOut);
        keeper.addLiquidity(id, ftOut, fiatOut, 1);
        uint256 shares = hook.shares(issuer) * 9_500 / 10_000;
        keeper.requestRemoveLiquidity(id, shares);
        vm.stopPrank();
    }
}
