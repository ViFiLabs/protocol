// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ThetaClockLib} from "src/lib/ThetaClockLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @dev Unit tests for the theta breach clock. `true` means theta is below the floor. The grace
/// window is 7 days, and a pause deadline of 0 means no pause.
contract ThetaClockTest is Test {
    using ThetaClockLib for DataTypes.ThetaClock;

    uint256 internal constant GRACE = 7 days;
    uint256 internal constant T0 = 1_000_000;

    function test_step_opensTheRecordAtTheCrossing() public pure {
        DataTypes.ThetaClock memory k;
        assertFalse(k.step(false, T0, 0, 0, GRACE), "a healthy reading opens nothing");
        assertEq(k.breachedAt, 0);

        assertTrue(k.step(true, T0 + 10, 0, 0, GRACE), "the crossing opens the record");
        assertEq(k.breachedAt, T0 + 10, "at the crossing, not at a later read");
        assertEq(k.breachTime(T0 + 100, 0, 0), 90);
    }

    function test_step_aDipAndUnwindInOneTimestampAddsNothing() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0, 0, 0, GRACE);

        assertEq(k.breachedAt, 0, "a record with no time on it clears");
        assertEq(k.breachTime(T0 + 30 days, 0, 0), 0);
        assertFalse(k.due(T0 + 30 days, 0, 0, GRACE));
    }

    /// @dev A stretch below that never paused stays below for the whole window: due on the
    /// window's last second and not one second before, however often it is read.
    function test_due_aContinuousBreachIsDueExactlyAtTheGraceWindow() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);

        k.step(true, T0 + GRACE - 1, 0, 0, GRACE);
        assertEq(k.breachTime(T0 + GRACE - 1, 0, 0), GRACE - 1);
        assertFalse(k.due(T0 + GRACE - 1, 0, 0, GRACE), "one second short");
        assertTrue(k.due(T0 + GRACE, 0, 0, GRACE), "due at the grace window");
        assertEq(k.breachedAt, T0, "a read inside the stretch does not move the record");
    }

    function test_step_accumulatesBreachesNetOfHalfRateRecovery() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 5, 0, 0, GRACE);
        k.step(true, T0 + 6, 0, 0, GRACE);

        assertEq(k.breachTime(T0 + 6, 0, 0), 4, "5 below, 1 above rounds up to 1 off");
        k.step(false, T0 + 8, 0, 0, GRACE);
        assertEq(k.breachTime(T0 + 8, 0, 0), 6, "and 2 more below");
    }

    /// @dev The run-down is rounded once over the whole stretch above, so a read at every second
    /// sees 9, 9, 8, 8, 7, 7 off a saved total of 10.
    function test_breachTime_roundsTheRunDownUpOnceOverTheWholeRecovery() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 10, 0, 0, GRACE);

        for (uint256 s = 1; s <= 6; s++) {
            assertEq(k.breachTime(T0 + 10 + s, 0, 0), 10 - (s + 1) / 2);
            k.step(false, T0 + 10 + s, 0, 0, GRACE);
        }
    }

    /// @dev Three seconds above take two off, and so do four.
    function test_step_anOddAndAnEvenRecoveryRoundTheSameWay() public pure {
        DataTypes.ThetaClock memory odd;
        odd.step(true, T0, 0, 0, GRACE);
        odd.step(false, T0 + 10, 0, 0, GRACE);
        odd.step(true, T0 + 13, 0, 0, GRACE);
        assertEq(odd.breachTime(T0 + 13, 0, 0), 8, "3 s above takes 2 off");

        DataTypes.ThetaClock memory even;
        even.step(true, T0, 0, 0, GRACE);
        even.step(false, T0 + 10, 0, 0, GRACE);
        even.step(true, T0 + 14, 0, 0, GRACE);
        assertEq(even.breachTime(T0 + 14, 0, 0), 8, "4 s above takes 2 off");
    }

    function test_step_aTwoSecondRecoveryDelaysTheCloseByThreeSeconds() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 6 days, 0, 0, GRACE);
        k.step(true, T0 + 6 days + 2, 0, 0, GRACE);

        assertEq(k.breachedAt, T0, "the record keeps its first measurement");
        assertFalse(k.due(T0 + GRACE + 2, 0, 0, GRACE));
        assertTrue(k.due(T0 + GRACE + 3, 0, 0, GRACE));
    }

    function test_step_clearsOnTheSecondThatRoundsRecoveryUpToTheBalance() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 3, 0, 0, GRACE);

        k.step(false, T0 + 7, 0, 0, GRACE);
        assertEq(k.breachedAt, T0, "4 s above leaves 1 s on record");
        assertEq(k.breachTime(T0 + 7, 0, 0), 1);

        k.step(false, T0 + 8, 0, 0, GRACE);
        assertEq(k.breachedAt, 0, "the fifth second rounds the run-down up to the total");
        assertEq(k.belowFor, 0);
        assertEq(k.since, 0);
    }

    function test_step_savesTheNetBreachCappedAtTheGraceWindow() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, T0 + 10, 0, GRACE);
        k.step(false, T0 + GRACE + 5, T0 + 10, 0, GRACE);
        assertEq(k.belowFor, GRACE - 5, "net of the 10 paused seconds");
        assertEq(k.pausedFor, 0);

        k.step(true, T0 + GRACE + 5, 0, 0, GRACE);
        k.step(false, T0 + GRACE + 15, 0, 0, GRACE);
        assertEq(k.belowFor, GRACE, "the overdue 5 s are not saved");
        assertEq(k.breachTime(T0 + GRACE + 15, 0, 0), GRACE);
    }

    /// @dev Thirty days below save one grace window, so a day above already keeps a zero-second
    /// dip from closing.
    function test_step_overdueTimeIsNotSaved() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 30 days, 0, 0, GRACE);
        assertEq(k.belowFor, GRACE);

        k.step(true, T0 + 31 days, 0, 0, GRACE);
        assertEq(k.breachTime(T0 + 31 days, 0, 0), GRACE - 12 hours);
        assertFalse(k.due(T0 + 31 days, 0, 0, GRACE));
    }

    function test_step_aDipAfterFullRecoveryOpensAFreshRecord() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        uint256 recoveredAt = T0 + 3 days;
        k.step(false, recoveredAt, 0, 0, GRACE);
        uint256 nextDip = recoveredAt + 6 days - 1;

        assertTrue(k.step(true, nextDip, 0, 0, GRACE), "the 3 day total ran out after 6 days above");
        assertEq(k.breachedAt, nextDip);
        assertEq(k.breachTime(nextDip, 0, 0), 0);
    }

    function test_step_aZeroSecondDipPreservesRecoveryRounding() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 8, 0, 0, GRACE);
        k.step(true, T0 + 9, 0, 0, GRACE);
        assertEq(k.breachTime(T0 + 9, 0, 0), 7);
        k.step(false, T0 + 9, 0, 0, GRACE);

        assertEq(k.breachTime(T0 + 10, 0, 0), 7, "2 s above, counted from the first lift");
        assertEq(k.breachTime(T0 + 11, 0, 0), 6);
    }

    /// @dev One hundred seconds above, each cut by a dip that ends at the timestamp it starts, run
    /// fifty seconds off, as one unbroken recovery would. Rounding each piece up would take all 100.
    function test_step_zeroSecondDipsDoNotSpeedTheRunDown() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 1 days, 0, 0, GRACE);

        for (uint256 s = 1; s <= 100; s++) {
            k.step(true, T0 + 1 days + s, 0, 0, GRACE);
            k.step(false, T0 + 1 days + s, 0, 0, GRACE);
        }
        assertEq(k.breachTime(T0 + 1 days + 100, 0, 0), 1 days - 50);
        assertEq(k.since, T0 + 1 days, "the recovery keeps its start");
    }

    function test_step_aDipThatLastsStartsANewRecovery() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 8, 0, 0, GRACE);
        k.step(true, T0 + 9, 0, 0, GRACE);
        k.step(false, T0 + 11, 0, 0, GRACE);
        assertEq(k.breachTime(T0 + 11, 0, 0), 9, "8, less 1 for the second above, plus 2 below");
        assertEq(k.breachTime(T0 + 13, 0, 0), 8);
    }

    /// @dev A lift and a dip at one timestamp earn no run-down, so the close lands on time.
    function test_step_aReturnAtOneTimestampRunsNothingDown() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 3 days, 0, 0, GRACE);
        k.step(true, T0 + 3 days, 0, 0, GRACE);

        assertEq(k.breachTime(T0 + 3 days, 0, 0), 3 days, "nothing off");
        assertFalse(k.due(T0 + GRACE - 1, 0, 0, GRACE));
        assertTrue(k.due(T0 + GRACE, 0, 0, GRACE), "due at the grace window, as with no return");
    }

    function test_due_needsThetaBelowTheFloor() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        assertTrue(k.due(T0 + GRACE, 0, 0, GRACE));

        k.step(false, T0 + GRACE, 0, 0, GRACE);
        assertFalse(k.due(T0 + GRACE, 0, 0, GRACE), "above the floor nothing is due");

        k.step(true, T0 + GRACE, 0, 0, GRACE);
        assertTrue(k.due(T0 + GRACE, 0, 0, GRACE), "no recovery time accrued");
    }

    /// @dev The case behind the flash-loan close: a full window on record, then one second above.
    function test_due_aFreshDipAfterOneSecondOfRecoveryIsNotDue() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        uint256 recovery = T0 + GRACE + 1 days;
        k.step(false, recovery, 0, 0, GRACE);

        assertEq(k.breachTime(recovery + 1, 0, 0), GRACE - 1);
        assertFalse(k.step(true, recovery + 1, 0, 0, GRACE));
        assertFalse(k.due(recovery + 1, 0, 0, GRACE), "a zero-second dip does not close it");
        assertTrue(k.due(recovery + 2, 0, 0, GRACE), "a dip held one second does");
    }

    /// @dev One day below and one day above, repeated: each pair adds 12 hours, so the record
    /// still reaches the window and closes a currency that sits below the floor half the time.
    function test_step_repeatedBreachesStillClose() public pure {
        DataTypes.ThetaClock memory k;
        uint256 t = T0;
        for (uint256 i = 0; i < 13; i++) {
            k.step(true, t, 0, 0, GRACE);
            assertFalse(k.due(t, 0, 0, GRACE));
            k.step(false, t + 1 days, 0, 0, GRACE);
            t += 2 days;
        }
        k.step(true, t, 0, 0, GRACE);
        assertEq(k.breachTime(t, 0, 0), 13 * 12 hours, "net total after 13 pairs");
        assertEq(k.breachedAt, T0, "one record across every pair");
        assertFalse(k.due(t + 12 hours - 1, 0, 0, GRACE));
        assertTrue(k.due(t + 12 hours, 0, 0, GRACE), "the 14th stretch closes it after 12 hours");
    }

    function test_breachTime_projectsTheHalfGraceThresholdDuringRecovery() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        uint256 recovery = T0 + GRACE;
        k.step(false, recovery, 0, 0, GRACE);

        assertEq(k.breachTime(recovery + GRACE, 0, 0), GRACE / 2);
        assertEq(k.breachTime(recovery + GRACE + 1, 0, 0), GRACE / 2 - 1);
    }

    /// @dev A 2-day pause inside a stretch below the floor adds 2 days to the window.
    function test_breachTime_netsPauseInsideAStretchBelow() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.repause(T0 + 1 days, 0, 0);

        assertEq(k.breachTime(T0 + 2 days, T0 + 3 days, 0), 1 days, "the running pause counts");
        assertEq(k.breachTime(T0 + 7 days, T0 + 3 days, 0), 5 days);
        assertFalse(k.due(T0 + GRACE + 2 days - 1, T0 + 3 days, 0, GRACE));
        assertTrue(k.due(T0 + GRACE + 2 days, T0 + 3 days, 0, GRACE));
    }

    /// @dev Only the part of a pause that overlaps a stretch below the floor counts.
    function test_breachTime_ignoresPauseWhileAboveTheFloor() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 1 days, 0, 0, GRACE);
        k.repause(T0 + 2 days, 0, 0);
        assertEq(k.pauseStartedAt, 0, "nothing to toll while above");

        k.step(true, T0 + 3 days, T0 + 4 days, 0, GRACE);
        assertEq(k.breachTime(T0 + 10 days, T0 + 4 days, 0), 6 days, "1 + 7 below, less 1 recovered and 1 paused");
    }

    /// @dev A currency pause runs from day 1 to day 5 and a global pause from day 4.5 to day 5.5.
    /// Theta lifts on day 3 and dips again on day 4. The pause tolls only the days below, counts the
    /// overlap once, and does not slow the run-down while above.
    function test_breachTime_aPauseAcrossALiftTollsOnlyTheTimeBelow() public pure {
        DataTypes.ThetaClock memory k;
        uint256 cUntil = T0 + 5 days;
        k.step(true, T0, 0, 0, GRACE);
        k.repause(T0 + 1 days, 0, 0);

        k.step(false, T0 + 3 days, cUntil, 0, GRACE);
        assertEq(k.belowFor, 1 days, "3 days below, 2 of them paused");
        assertEq(k.breachTime(T0 + 4 days, cUntil, 0), 12 hours, "the pause does not slow the run-down");

        k.step(true, T0 + 4 days, cUntil, 0, GRACE);
        k.repause(T0 + 4 days + 12 hours, cUntil, 0);
        uint256 gUntil = T0 + 5 days + 12 hours;

        assertEq(k.breachTime(T0 + 7 days, cUntil, gUntil), 2 days, "12 h saved plus 3 days less 1.5 paused");
        assertFalse(k.due(T0 + 12 days - 1, cUntil, gUntil, GRACE));
        assertTrue(k.due(T0 + 12 days, cUntil, gUntil, GRACE));
    }

    function test_repause_anEarlyReleaseStopsTheToll() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.repause(T0 + 1 days, 0, 0);
        k.repause(T0 + 2 days, T0 + 5 days, 0);

        assertEq(k.pausedFor, 1 days);
        assertEq(k.breachTime(T0 + 4 days, T0 + 2 days, 0), 3 days);
    }

    /// @dev The global pause tolls the window like a currency pause does.
    function test_breachTime_netsAGlobalPauseInsideAStretchBelow() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.repause(T0 + 1 days, 0, 0);

        assertEq(k.breachTime(T0 + 2 days, 0, T0 + 3 days), 1 days, "the running pause counts");
        assertEq(k.breachTime(T0 + 7 days, 0, T0 + 3 days), 5 days, "the expired pause keeps its toll");
        assertFalse(k.due(T0 + GRACE + 2 days - 1, 0, T0 + 3 days, GRACE));
        assertTrue(k.due(T0 + GRACE + 2 days, 0, T0 + 3 days, GRACE));
    }

    /// @dev Both scopes paused over the same 2 days toll 2 days, not 4.
    function test_breachTime_aCurrencyAndAGlobalPauseThatOverlapCountOnce() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.repause(T0 + 1 days, 0, 0);

        assertEq(k.breachTime(T0 + 7 days, T0 + 3 days, T0 + 3 days), 5 days, "7 days below less 2 paused");
    }

    /// @dev A currency pause that runs 1 day past the global pause adds that day on top.
    function test_breachTime_aPartialOverlapTollsTheUnion() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.repause(T0 + 1 days, 0, 0);

        assertEq(k.breachTime(T0 + 7 days, T0 + 4 days, T0 + 3 days), 4 days, "3 days of union paused");
    }

    /// @dev A global pause released early tolls only the time it ran.
    function test_repause_anEarlyReleaseOfTheGlobalPauseStopsTheToll() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.repause(T0 + 1 days, 0, 0);
        k.repause(T0 + 2 days, 0, T0 + 5 days);

        assertEq(k.pausedFor, 1 days);
        assertEq(k.breachTime(T0 + 4 days, 0, T0 + 2 days), 3 days);
    }

    /// @dev A global pause during a stretch above the floor tolls nothing.
    function test_breachTime_ignoresAGlobalPauseWhileAboveTheFloor() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 1 days, 0, 0, GRACE);
        k.repause(T0 + 2 days, 0, 0);
        assertEq(k.pauseStartedAt, 0, "nothing to toll while above");

        k.step(true, T0 + 3 days, 0, T0 + 4 days, GRACE);
        assertEq(k.breachTime(T0 + 10 days, 0, T0 + 4 days), 6 days, "1 + 7 below, less 1 recovered and 1 paused");
    }

    /// @dev Over random pause changes of both scopes in one stretch below the floor, the clock
    /// equals the count of hours that at least one pause covered, taken from a bitmap.
    function test_fuzz_breachTime_equalsTheUnionOfThePauseIntervals(uint256 seed) public pure {
        uint256 hrs = 1 hours;
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);

        uint256[2] memory start;
        uint256[2] memory until;
        bool[200] memory covered;
        uint256 t = T0;
        for (uint256 i = 0; i < 6; i++) {
            seed = uint256(keccak256(abi.encode(seed)));
            t += (seed % 20) * hrs;
            uint256 scope = (seed >> 8) & 1;
            uint256 newUntil = t + ((seed >> 16) % 30) * hrs;

            _mark(covered, start[scope], until[scope] < t ? until[scope] : t);
            k.repause(t, until[0], until[1]);
            start[scope] = t;
            until[scope] = newUntil;
        }
        t += ((seed >> 32) % 20) * hrs;
        for (uint256 s = 0; s < 2; s++) {
            _mark(covered, start[s], until[s] < t ? until[s] : t);
        }

        uint256 hoursCovered;
        for (uint256 h = 0; h < covered.length; h++) {
            if (covered[h]) hoursCovered++;
        }
        assertEq(k.breachTime(t, until[0], until[1]), (t - T0) - hoursCovered * hrs);
    }

    function _mark(bool[200] memory covered, uint256 from, uint256 to) private pure {
        if (from == 0) return;
        for (uint256 x = from; x < to; x += 1 hours) {
            covered[(x - T0) / 1 hours] = true;
        }
    }

    struct History {
        uint256 time;
        uint256 currencyPause;
        uint256 globalPause;
    }

    /// @dev Over random histories at day scale: the total never falls while below the floor, never
    /// rises above it, never exceeds the record's age, and a dip right after time above is not due.
    function test_fuzz_breachTime_isBoundedAcrossRecoveriesAndPauses(uint256 seed) public pure {
        DataTypes.ThetaClock memory k;
        History memory h = History(T0, 0, 0);
        for (uint256 i = 0; i < 32; i++) {
            seed = uint256(keccak256(abi.encode(seed)));
            uint256 t = h.time + (seed % 3 days);
            bool below = ((seed >> 32) & 1) == 1;
            bool hadRecovery = k.breachedAt != 0 && !k.below && t > k.since;

            uint256 prior = k.breachTime(h.time, h.currencyPause, h.globalPause);
            if (k.below) assertGe(k.breachTime(t, h.currencyPause, h.globalPause), prior, "below never falls");
            else assertLe(k.breachTime(t, h.currencyPause, h.globalPause), prior, "above never rises");

            k.step(below, t, h.currencyPause, h.globalPause, GRACE);
            uint256 net = k.breachTime(t, h.currencyPause, h.globalPause);
            if (k.breachedAt == 0) assertEq(net, 0);
            else assertLe(net, t - k.breachedAt);
            if (!k.below) assertLe(k.belowFor, GRACE, "a saved total is capped");
            if (hadRecovery && below) assertFalse(k.due(t, h.currencyPause, h.globalPause, GRACE));

            k.repause(t, h.currencyPause, h.globalPause);
            if (((seed >> 33) & 1) == 1) h.currencyPause = t + ((seed >> 40) % 3 days);
            else h.globalPause = t + ((seed >> 40) % 3 days);
            h.time = t;
        }
    }
}

/// @dev Drives one clock the way `TerminationLib` does, and keeps beside it a model of the rule
/// that counts every second on its own: a second below the floor adds one unless a pause covers it,
/// and each stretch above takes half its length off, rounded up. The grace window is 40 seconds,
/// so short histories reach every case: a close, a cap, a run-down to zero and pauses.
contract ThetaClockHandler is Test {
    using ThetaClockLib for DataTypes.ThetaClock;

    uint256 public constant GRACE = 40;
    uint256 internal constant MAX_WAIT = 20;
    uint256 internal constant MAX_PAUSE = 30;

    uint256 public time = 1_000_000;
    uint256 public cUntil;
    uint256 public gUntil;
    DataTypes.ThetaClock internal clock;

    // The model.
    bool public modelBelow;
    uint256 internal saved; // the total when the last stretch below ended, capped
    uint256 internal run; // unpaused seconds in the open stretch below
    uint256 internal recovery; // seconds in the current stretch above
    uint256 internal heldRecovery; // the stretch above that the open stretch below cut
    bool internal freshDip; // the open stretch below has not yet lasted a second

    uint256 public calls;
    bool public zeroDipAfterRecoveryWasDue;
    bool public spentRecordSurvivedASync;

    /// @notice Lets time pass with theta where it is.
    function wait(uint256 dt) public {
        calls++;
        dt = bound(dt, 1, MAX_WAIT);
        for (uint256 i = 0; i < dt; i++) {
            _tick();
        }
    }

    /// @notice A write moves theta across the floor.
    function flip() public {
        calls++;
        _flip();
    }

    /// @notice A dip and its unwind in one timestamp.
    function dipAndLift() public {
        calls++;
        if (modelBelow) return;
        _flip();
        _flip();
    }

    /// @notice A lift and a dip in one timestamp.
    function liftAndDip() public {
        calls++;
        if (!modelBelow) return;
        _flip();
        _flip();
    }

    /// @notice The Guardian sets a pause, or releases one early with a zero duration.
    function pause(bool global, uint256 duration) public {
        calls++;
        _setPause(global, time + bound(duration, 0, MAX_PAUSE));
    }

    /// @notice The Guardian sets a pause again to the deadline it already has.
    function renewPause(bool global) public {
        calls++;
        uint256 until = global ? gUntil : cUntil;
        _setPause(global, until > time ? until : time);
    }

    /// @notice A write that does not move theta across the floor.
    function observe() public {
        calls++;
        _sync(modelBelow);
    }

    function libBreachTime() external view returns (uint256) {
        DataTypes.ThetaClock memory k = clock;
        return k.breachTime(time, cUntil, gUntil);
    }

    function libDue() external view returns (bool) {
        DataTypes.ThetaClock memory k = clock;
        return k.due(time, cUntil, gUntil, GRACE);
    }

    function libClock() external view returns (DataTypes.ThetaClock memory) {
        return clock;
    }

    function modelBreachTime() public view returns (uint256) {
        return modelBelow ? _runDown(saved, heldRecovery) + run : _runDown(saved, recovery);
    }

    function modelDue() external view returns (bool) {
        return modelBelow && modelBreachTime() >= GRACE;
    }

    function _tick() internal {
        if (modelBelow) {
            freshDip = false;
            bool paused = time < cUntil || time < gUntil;
            if (!paused) run++;
        } else {
            recovery++;
        }
        time++;
    }

    function _flip() internal {
        bool dipping = !modelBelow;
        _sync(dipping);
        if (dipping) {
            heldRecovery = recovery;
            run = 0;
            freshDip = true;
            modelBelow = true;
            DataTypes.ThetaClock memory k = clock;
            if (recovery > 0 && k.due(time, cUntil, gUntil, GRACE)) zeroDipAfterRecoveryWasDue = true;
        } else {
            if (freshDip) {
                // A stretch below that lasted no time: the cut stretch above goes on.
                recovery = heldRecovery;
            } else {
                uint256 total = _runDown(saved, heldRecovery) + run;
                saved = total < GRACE ? total : GRACE;
                recovery = 0;
            }
            heldRecovery = 0;
            run = 0;
            freshDip = false;
            modelBelow = false;
        }
    }

    /// @dev The same step and the same write condition as `TerminationLib`'s sync.
    function _sync(bool below) internal {
        DataTypes.ThetaClock memory k = clock;
        (uint40 breachedAt, uint40 since, bool wasBelow) = (k.breachedAt, k.since, k.below);
        bool flips = below != wasBelow;
        k.step(below, time, flips ? cUntil : 0, flips ? gUntil : 0, GRACE);
        if (k.breachedAt != breachedAt || k.since != since || k.below != wasBelow) clock = k;

        DataTypes.ThetaClock memory stored = clock;
        if (!stored.below && stored.breachedAt != 0 && stored.breachTime(time, 0, 0) == 0) {
            spentRecordSurvivedASync = true;
        }
    }

    /// @dev The same order as `TerminationLib.repause`: settle under the old deadlines, then set.
    function _setPause(bool global, uint256 until) internal {
        DataTypes.ThetaClock memory k = clock;
        if (k.below) {
            k.repause(time, cUntil, gUntil);
            clock = k;
        }
        if (global) gUntil = until;
        else cUntil = until;
    }

    function _runDown(uint256 total, uint256 secondsAbove) internal pure returns (uint256) {
        uint256 off = (secondsAbove + 1) / 2;
        return total > off ? total - off : 0;
    }
}

/// @dev Fuzz tests that drive the handler with seeded histories.
contract ThetaClockHistoryTest is Test {
    uint256 internal constant STEPS = 48;

    /// @dev A scripted history through a close, a cap, two pauses, both zero-second cases and a
    /// run-down to zero, checked against the per-second model at every step.
    function test_model_aScriptedHistoryMatchesTheClock() public {
        ThetaClockHandler h = new ThetaClockHandler();
        uint256 grace = h.GRACE();

        h.flip();
        h.wait(20);
        h.pause(false, 10);
        h.wait(20);
        _check(h);
        assertEq(h.libBreachTime(), 30, "40 s below, 10 of them paused");
        h.wait(10);
        assertTrue(h.libDue(), "the window is reached");
        h.wait(15);
        h.liftAndDip();
        _check(h);
        assertEq(h.libBreachTime(), grace, "the lift saved one capped window");
        h.flip();
        h.wait(1);
        h.dipAndLift();
        h.wait(3);
        h.pause(true, 30);
        h.flip();
        _check(h);
        assertEq(h.libBreachTime(), grace - 2, "4 s above in two odd pieces round once");
        assertFalse(h.libDue(), "the dip after a recovery is not due");
        h.wait(20);
        _check(h);
        h.flip();
        h.wait(20);
        h.wait(20);
        h.wait(20);
        h.wait(20);
        h.observe();
        _check(h);
        assertEq(h.libClock().breachedAt, 0, "the record ran out and cleared");
    }

    /// @dev Over random histories the clock equals the per-second model after every step.
    function test_fuzz_step_matchesThePerSecondModel(uint256 seed) public {
        ThetaClockHandler h = new ThetaClockHandler();
        for (uint256 i = 0; i < STEPS; i++) {
            seed = uint256(keccak256(abi.encode(seed)));
            _act(h, seed);
            _check(h);
        }
        assertFalse(h.zeroDipAfterRecoveryWasDue());
        assertFalse(h.spentRecordSurvivedASync());
    }

    /// @dev The same history on two clocks. The second one is also synced in the middle of every
    /// wait and after it, and has each pause renewed to the deadline it holds. Neither the net time
    /// nor the due result moves apart.
    function test_fuzz_step_extraObservationsDoNotChangeTheClock(uint256 seed) public {
        ThetaClockHandler sparse = new ThetaClockHandler();
        ThetaClockHandler frequent = new ThetaClockHandler();
        for (uint256 i = 0; i < STEPS; i++) {
            seed = uint256(keccak256(abi.encode(seed)));
            if (seed % 7 == 0) {
                uint256 dt = 1 + ((seed >> 8) % 20);
                sparse.wait(dt);
                if (dt > 1) {
                    frequent.wait(dt / 2);
                    frequent.observe();
                    frequent.renewPause(((seed >> 16) & 1) == 1);
                    frequent.wait(dt - dt / 2);
                } else {
                    frequent.wait(dt);
                }
                frequent.observe();
            } else {
                _act(sparse, seed);
                _act(frequent, seed);
            }
            assertEq(frequent.time(), sparse.time());
            assertEq(frequent.libBreachTime(), sparse.libBreachTime(), "net time");
            assertEq(frequent.libDue(), sparse.libDue(), "due");
            _check(frequent);
        }
    }

    function _act(ThetaClockHandler h, uint256 seed) internal {
        uint256 action = seed % 7;
        if (action == 0) h.wait(1 + ((seed >> 8) % 20));
        else if (action == 1) h.flip();
        else if (action == 2) h.dipAndLift();
        else if (action == 3) h.liftAndDip();
        else if (action == 4) h.pause(((seed >> 16) & 1) == 1, (seed >> 24) % 31);
        else if (action == 5) h.renewPause(((seed >> 16) & 1) == 1);
        else h.observe();
    }

    function _check(ThetaClockHandler h) internal view {
        assertEq(h.libBreachTime(), h.modelBreachTime(), "net time against the model");
        assertEq(h.libDue(), h.modelDue(), "due against the model");
        assertEq(h.libClock().below, h.modelBelow(), "side of the floor");
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract ThetaClockInvariantTest is Test {
    ThetaClockHandler internal handler;

    function setUp() public {
        handler = new ThetaClockHandler();
        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = ThetaClockHandler.wait.selector;
        selectors[1] = ThetaClockHandler.flip.selector;
        selectors[2] = ThetaClockHandler.dipAndLift.selector;
        selectors[3] = ThetaClockHandler.liftAndDip.selector;
        selectors[4] = ThetaClockHandler.pause.selector;
        selectors[5] = ThetaClockHandler.renewPause.selector;
        selectors[6] = ThetaClockHandler.observe.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    function invariant_netTimeMatchesThePerSecondModel() public view {
        assertEq(handler.libBreachTime(), handler.modelBreachTime());
    }

    function invariant_dueMatchesThePerSecondModel() public view {
        assertEq(handler.libDue(), handler.modelDue());
        assertEq(handler.libClock().below, handler.modelBelow());
    }

    function invariant_aZeroSecondDipAfterARecoveryIsNeverDue() public view {
        assertFalse(handler.zeroDipAfterRecoveryWasDue());
    }

    function invariant_aSpentRecordClearsAtTheNextSync() public view {
        assertFalse(handler.spentRecordSurvivedASync());
    }

    function invariant_aSavedTotalIsCappedAtTheGraceWindow() public view {
        DataTypes.ThetaClock memory k = handler.libClock();
        if (!k.below) assertLe(k.belowFor, handler.GRACE());
        if (k.breachedAt == 0) assertEq(handler.libBreachTime(), 0);
    }
}
