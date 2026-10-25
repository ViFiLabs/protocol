// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The rule that makes a theta termination due: theta below its floor for a total of one
/// grace window, net of paused time. Time that a currency pause and the global pause both cover
/// counts once. A return above the floor stops the clock. It clears the record
/// only after it holds for a full grace window. A dip that starts and ends at one timestamp does not
/// restart that hold.
/// @dev Call `step` at every write that can move theta, so each stretch is measured exactly.
library ThetaClockLib {
    using SafeCast for uint256;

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
        if (k.breachedAt != 0 && !k.below && t - k.since >= grace) _clear(k);

        if (k.breachedAt == 0) {
            if (!below) return false;
            k.breachedAt = k.since = t.toUint40();
            _startBelow(k, t);
            return true;
        }
        if (below == k.below) return false;

        if (below) {
            _startBelow(k, t);
        } else {
            k.belowFor = (k.belowFor + t - k.since).toUint40();
            _settlePause(k, t, cUntil, gUntil);
            // A stretch below that ends at the timestamp it started keeps the hold it interrupted.
            k.since = t == k.since ? k.heldSince : t.toUint40();
            k.below = false;
        }
    }

    /// @notice Adds the paused time earned so far, then restarts the pause count from `t`.
    /// @dev Call it when the currency pause or the global pause changes. A pause that ended before
    /// `t` adds nothing more, because it counts only up to its deadline.
    /// @param cOld The currency pause deadline before the change.
    /// @param gOld The global pause deadline before the change.
    function repause(DataTypes.ThetaClock memory k, uint256 t, uint256 cOld, uint256 gOld) internal pure {
        _settlePause(k, t, cOld, gOld);
        if (k.below) k.pauseStartedAt = t.toUint40();
    }

    /// @notice Seconds of breach at time `t`: the time below the floor, net of paused time.
    function breachTime(DataTypes.ThetaClock memory k, uint256 t, uint256 cUntil, uint256 gUntil)
        internal
        pure
        returns (uint256)
    {
        uint256 b = k.belowFor;
        uint256 p = k.pausedFor;
        if (k.below) {
            b += t - k.since;
            p += _pausedSince(k, t, cUntil, gUntil);
        }
        return b > p ? b - p : 0;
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

    function _settlePause(DataTypes.ThetaClock memory k, uint256 t, uint256 cUntil, uint256 gUntil) private pure {
        k.pausedFor = (k.pausedFor + _pausedSince(k, t, cUntil, gUntil)).toUint40();
        k.pauseStartedAt = 0;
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
