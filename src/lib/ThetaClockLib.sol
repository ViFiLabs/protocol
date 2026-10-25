// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The rule that makes a theta termination due: theta below its floor for a total of one
/// grace window, net of paused time. A return above the floor stops the clock. It clears the record
/// only after it holds for a full grace window. A dip that starts and ends at one timestamp does not
/// restart that hold.
/// @dev Call `step` at every write that can move theta, so each stretch is measured exactly.
library ThetaClockLib {
    using SafeCast for uint256;

    /// @notice Moves the clock to time `t`, where theta is `below` the floor or not.
    /// @param pausedUntil The currency's pause deadline.
    /// @param grace The grace window, in seconds.
    /// @return opened True when this step opened a new breach record.
    function step(DataTypes.ThetaClock memory k, bool below, uint256 t, uint256 pausedUntil, uint256 grace)
        internal
        pure
        returns (bool opened)
    {
        if (k.breachedAt != 0 && !k.below && t - k.since >= grace) _clear(k);

        if (k.breachedAt == 0) {
            if (!below) return false;
            k.breachedAt = k.since = t.toUint40();
            _startBelow(k, t, pausedUntil);
            return true;
        }
        if (below == k.below) return false;

        if (below) {
            _startBelow(k, t, pausedUntil);
        } else {
            k.belowFor = (k.belowFor + t - k.since).toUint40();
            _settlePause(k, t, pausedUntil);
            // A stretch below that ends at the timestamp it started keeps the hold it interrupted.
            k.since = t == k.since ? k.heldSince : t.toUint40();
            k.below = false;
        }
    }

    /// @notice Settles the pause that ends or changes at time `t`, then starts the new one.
    /// @param oldUntil The pause deadline before the change.
    /// @param newUntil The pause deadline after the change.
    function repause(DataTypes.ThetaClock memory k, uint256 t, uint256 oldUntil, uint256 newUntil) internal pure {
        _settlePause(k, t, oldUntil);
        if (k.below && t < newUntil) k.pauseStartedAt = t.toUint40();
    }

    /// @notice Seconds of breach at time `t`: the time below the floor, net of paused time.
    function breachTime(DataTypes.ThetaClock memory k, uint256 t, uint256 pausedUntil) internal pure returns (uint256) {
        uint256 b = k.belowFor;
        uint256 p = k.pausedFor;
        if (k.below) {
            b += t - k.since;
            p += _pausedSince(k.pauseStartedAt, t, pausedUntil);
        }
        return b > p ? b - p : 0;
    }

    /// @notice True when termination is due at time `t`.
    function due(DataTypes.ThetaClock memory k, uint256 t, uint256 pausedUntil, uint256 grace)
        internal
        pure
        returns (bool)
    {
        return k.below && breachTime(k, t, pausedUntil) >= grace;
    }

    function _startBelow(DataTypes.ThetaClock memory k, uint256 t, uint256 pausedUntil) private pure {
        k.heldSince = k.since;
        k.since = t.toUint40();
        k.below = true;
        k.pauseStartedAt = t < pausedUntil ? t.toUint40() : 0;
    }

    function _settlePause(DataTypes.ThetaClock memory k, uint256 t, uint256 pausedUntil) private pure {
        k.pausedFor = (k.pausedFor + _pausedSince(k.pauseStartedAt, t, pausedUntil)).toUint40();
        k.pauseStartedAt = 0;
    }

    /// @dev The pause clips to its deadline, so time after the deadline never counts as paused.
    function _pausedSince(uint256 startedAt, uint256 t, uint256 pausedUntil) private pure returns (uint256) {
        if (startedAt == 0) return 0;
        uint256 end = t < pausedUntil ? t : pausedUntil;
        return end > startedAt ? end - startedAt : 0;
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
