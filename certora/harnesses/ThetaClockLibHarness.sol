// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {ThetaClockLib} from "src/lib/ThetaClockLib.sol";

// ThetaClockLib on a scene of its own, over one theta clock in storage left free, so the clock's laws are checked
// over the real bodies; each function forwards its arguments unchanged, and step writes the clock back as the core
// does (TerminationLib copies a clock to memory, steps it and stores it).
contract ThetaClockLibHarness {
    DataTypes.ThetaClock internal clock;

    // ThetaClockLib.step is internal and moves a memory copy of the clock.
    function step(bool below, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) external returns (bool opened) {
        DataTypes.ThetaClock memory k = clock;
        opened = ThetaClockLib.step(k, below, t, cUntil, gUntil, grace);
        clock = k;
    }

    // ThetaClockLib.breachTime is internal.
    function breachTime(uint256 t, uint256 cUntil, uint256 gUntil) external view returns (uint256) {
        return ThetaClockLib.breachTime(clock, t, cUntil, gUntil);
    }

    // ThetaClockLib.due is internal.
    function due(uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) external view returns (bool) {
        return ThetaClockLib.due(clock, t, cUntil, gUntil, grace);
    }

    // Reads of the clock's fields, so a rule sees the clock before and after a step; no arithmetic.
    function breachedAt() external view returns (uint256) {
        return clock.breachedAt;
    }

    function since() external view returns (uint256) {
        return clock.since;
    }

    function belowFor() external view returns (uint256) {
        return clock.belowFor;
    }

    function pauseStartedAt() external view returns (uint256) {
        return clock.pauseStartedAt;
    }

    function below() external view returns (bool) {
        return clock.below;
    }
}
