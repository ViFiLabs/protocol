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

        assertEq(k.breachTime(T0 + 30 days, 0, 0), 0);
        assertFalse(k.due(T0 + 30 days, 0, 0, GRACE));
    }

    /// @dev A healthy currency pushed under the floor for 2 seconds, twice, one grace window
    /// apart. Each dip adds only its own length, so termination is not due.
    function test_step_aDipThatIsUnwoundAddsOnlyItsLength() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 2, 0, 0, GRACE);
        k.step(true, T0 + GRACE, 0, 0, GRACE);

        assertEq(k.breachTime(T0 + GRACE, 0, 0), 2, "the first dip only");
        assertFalse(k.due(T0 + GRACE, 0, 0, GRACE), "not due");

        k.step(false, T0 + GRACE + 2, 0, 0, GRACE);
        assertEq(k.breachTime(T0 + GRACE + 2, 0, 0), 4);
    }

    /// @dev A failing currency lifted over the floor for one block on day 6. The lift stops the
    /// clock for 2 seconds, and the clock reaches the grace window 2 seconds late.
    function test_step_aShortLiftStopsTheClockButDoesNotClearIt() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 6 days, 0, 0, GRACE);
        k.step(true, T0 + 6 days + 2, 0, 0, GRACE);

        assertEq(k.breachedAt, T0, "the record stands");
        assertFalse(k.due(T0 + GRACE + 1, 0, 0, GRACE), "the lift paused the clock");
        assertTrue(k.due(T0 + GRACE + 2, 0, 0, GRACE), "due 2 seconds late");
    }

    function test_step_aLiftThatHoldsAGraceWindowClearsTheRecord() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 1 days, 0, 0, GRACE);

        k.step(false, T0 + 1 days + GRACE - 1, 0, 0, GRACE);
        assertEq(k.breachedAt, T0, "one second short of the hold");

        k.step(false, T0 + 1 days + GRACE, 0, 0, GRACE);
        assertEq(k.breachedAt, 0, "the cure held");
        assertEq(k.belowFor, 0);
    }

    /// @dev The hold is measured from the recovery to the next write, so a dip after a full hold
    /// opens a fresh record with no time carried over.
    function test_step_aDipAfterAHeldCureOpensAFreshRecord() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 3 days, 0, 0, GRACE);

        assertTrue(k.step(true, T0 + 3 days + GRACE, 0, 0, GRACE), "a new record");
        assertEq(k.breachedAt, T0 + 3 days + GRACE);
        assertEq(k.breachTime(T0 + 3 days + GRACE, 0, 0), 0, "nothing carried over");
    }

    /// @dev A dip and its unwind at one timestamp after a recovery: the hold keeps its start, so
    /// the record clears one grace window after the recovery.
    function test_step_aZeroSecondDipKeepsTheHold() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 1 days, 0, 0, GRACE);
        k.step(true, T0 + 7 days, 0, 0, GRACE);
        k.step(false, T0 + 7 days, 0, 0, GRACE);
        assertEq(k.breachTime(T0 + 7 days, 0, 0), 1 days, "the round trip added no time below");

        k.step(false, T0 + 1 days + GRACE, 0, 0, GRACE);
        assertEq(k.breachedAt, 0, "the cure held a full window above the floor");
    }

    /// @dev A dip that lasts into a later timestamp restarts the hold.
    function test_step_aDipThatLastsRestartsTheHold() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + 1 days, 0, 0, GRACE);
        k.step(true, T0 + 7 days, 0, 0, GRACE);
        k.step(false, T0 + 7 days + 2, 0, 0, GRACE);

        k.step(false, T0 + 1 days + GRACE, 0, 0, GRACE);
        assertEq(k.breachedAt, T0, "the hold restarted at the end of the dip");
        k.step(false, T0 + 7 days + 2 + GRACE, 0, 0, GRACE);
        assertEq(k.breachedAt, 0, "the restarted hold held");
    }

    function test_due_needsThetaBelowTheFloor() public pure {
        DataTypes.ThetaClock memory k;
        k.step(true, T0, 0, 0, GRACE);
        k.step(false, T0 + GRACE + 1 days, 0, 0, GRACE);
        assertFalse(k.due(T0 + GRACE + 1 days, 0, 0, GRACE), "above the floor now");

        k.step(true, T0 + GRACE + 2 days, 0, 0, GRACE);
        assertTrue(k.due(T0 + GRACE + 2 days, 0, 0, GRACE), "below again before the cure held");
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
        assertEq(k.breachTime(T0 + 10 days, T0 + 4 days, 0), 7 days, "1 + 7 below, less 1 paused");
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
        assertEq(k.breachTime(T0 + 10 days, 0, T0 + 4 days), 7 days, "1 + 7 below, less 1 paused");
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

    /// @dev Over any sequence of writes, the breach time never exceeds the age of the record, and
    /// it never falls while the same record stays open.
    function test_fuzz_breachTime_isBoundedAndMonotone(uint256 seed) public pure {
        DataTypes.ThetaClock memory k;
        uint256 t = T0;
        uint256 lastRecord;
        uint256 lastTime;
        for (uint256 i = 0; i < 32; i++) {
            seed = uint256(keccak256(abi.encode(seed)));
            t += seed % 3 days;
            bool opened = k.step((seed & 1) == 1, t, 0, 0, GRACE);

            uint256 bt = k.breachTime(t, 0, 0);
            if (k.breachedAt == 0) {
                assertEq(bt, 0);
            } else {
                assertLe(bt, t - k.breachedAt, "bounded by the age of the record");
                if (!opened && k.breachedAt == lastRecord) assertGe(bt, lastTime, "monotone");
            }
            lastRecord = k.breachedAt;
            lastTime = bt;
        }
    }
}
