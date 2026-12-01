// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The rule that makes a theta termination due: theta below its floor with a net breach total
/// of at least one grace window. Time below the floor adds to the total, net of paused time; time that
/// a currency pause and the global pause both cover counts once. When a stretch below ends, the total
/// is saved, capped at the grace window. Time above the floor runs the saved total down at half rate,
/// rounded up once for each stretch above, and the record clears at zero.
/// @dev Call `step` at every write that can move theta, so each stretch is measured at its endpoints.
library ThetaClockLib {
    using SafeCast for uint256;

    /// @dev Seconds above the floor that run one second off the saved total.
    uint256 internal constant RECOVERY_SECONDS_PER_BREACH_SECOND = 2;

    /// @notice Moves the clock to time `t`, where theta is `below` the floor or not.
    /// @param cUntil The currency's pause deadline.
    /// @param gUntil The global pause deadline.
    /// @param grace The grace window, in seconds.
    /// @return opened True when this step opened a new breach record.
    function step(DataTypes.ThetaClock memory k, bool below, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace)
        internal
        pure
        returns (bool opened)
    {
        if (k.breachedAt != 0 && !k.below && breachTime(k, t, 0, 0) == 0) _clear(k);

        if (k.breachedAt == 0) {
            if (!below) return false;
            k.breachedAt = t.toUint40();
            _startBelow(k, t);
            return true;
        }
        if (below == k.below) return false;

        if (below) {
            _startBelow(k, t);
            return false;
        }

        if (k.heldSince != 0 && t == k.since) {
            // A stretch below that ends at the timestamp it started resumes the recovery it cut, so
            // that recovery is rounded once over its whole length.
            k.since = k.heldSince;
        } else {
            uint256 net = breachTime(k, t, cUntil, gUntil);
            if (net == 0) {
                _clear(k);
                return false;
            }
            k.belowFor = Math.min(net, grace).toUint40();
            k.since = t.toUint40();
        }
        k.heldSince = 0;
        k.pausedFor = 0;
        k.pauseStartedAt = 0;
        k.below = false;
    }

    /// @notice Adds the paused time earned so far, then restarts the pause count from `t`.
    /// @dev Call it when the currency pause or the global pause changes. A pause that ended before
    /// `t` adds nothing more, because it counts only up to its deadline. Above the floor it does nothing.
    /// @param cOld The currency pause deadline before the change.
    /// @param gOld The global pause deadline before the change.
    function repause(DataTypes.ThetaClock memory k, uint256 t, uint256 cOld, uint256 gOld) internal pure {
        if (!k.below) return;
        k.pausedFor = (k.pausedFor + _pausedSince(k, t, cOld, gOld)).toUint40();
        k.pauseStartedAt = t.toUint40();
    }

    /// @notice Net breach time at `t`, in seconds: the saved total less the recovery earned since it was
    /// saved, plus the time below the floor in the open stretch, net of paused time.
    function breachTime(DataTypes.ThetaClock memory k, uint256 t, uint256 cUntil, uint256 gUntil)
        internal
        pure
        returns (uint256)
    {
        if (!k.below) return _afterRecovery(k.belowFor, t - k.since);

        // A dip that cut a recovery has not folded that recovery's credit into belowFor yet, so it is
        // applied here, rounded once over the whole recovery.
        uint256 saved = k.heldSince != 0 ? _afterRecovery(k.belowFor, k.since - k.heldSince) : k.belowFor;
        // The paused time sits inside the open stretch, so it never exceeds the stretch's length.
        uint256 netBelow = t - k.since - k.pausedFor - _pausedSince(k, t, cUntil, gUntil);
        return saved + netBelow;
    }

    /// @notice True when termination is due at time `t`.
    function due(DataTypes.ThetaClock memory k, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace)
        internal
        pure
        returns (bool)
    {
        return k.below && breachTime(k, t, cUntil, gUntil) >= grace;
    }

    function _startBelow(DataTypes.ThetaClock memory k, uint256 t) private pure {
        k.heldSince = k.since;
        k.since = t.toUint40();
        k.below = true;
        k.pauseStartedAt = t.toUint40();
    }

    /// @dev The saved total less the recovery earned over `elapsed` seconds above the floor, rounded up.
    function _afterRecovery(uint256 saved, uint256 elapsed) private pure returns (uint256) {
        uint256 recovered = Math.ceilDiv(elapsed, RECOVERY_SECONDS_PER_BREACH_SECOND);
        return saved > recovered ? saved - recovered : 0;
    }

    /// @dev Both pauses run from `pauseStartedAt` to their own deadlines: each one began by then,
    /// because `repause` restarts the start at every change. So the paused seconds, with the overlap
    /// counted once, are the longer of the two clipped lengths.
    function _pausedSince(DataTypes.ThetaClock memory k, uint256 t, uint256 cUntil, uint256 gUntil)
        private
        pure
        returns (uint256)
    {
        uint256 start = k.pauseStartedAt;
        if (start == 0) return 0;
        uint256 until = cUntil > gUntil ? cUntil : gUntil;
        uint256 end = t < until ? t : until;
        return end > start ? end - start : 0;
    }

    function _clear(DataTypes.ThetaClock memory k) private pure {
        k.breachedAt = 0;
        k.since = 0;
        k.heldSince = 0;
        k.belowFor = 0;
        k.pausedFor = 0;
        k.pauseStartedAt = 0;
        k.below = false;
    }
}
