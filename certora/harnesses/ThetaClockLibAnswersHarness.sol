// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ThetaClockLibRepauseHarness} from "./ThetaClockLibRepauseHarness.sol";

// The theta clock slice with its pause change and two more reads: the start of the recovery the open stretch cut and
// the paused seconds settled inside that stretch, so a rule can state the order the breach time subtracts in. It adds
// no storage and no arithmetic.
contract ThetaClockLibAnswersHarness is ThetaClockLibRepauseHarness {
    function heldSince() external view returns (uint256) {
        return clock.heldSince;
    }

    function pausedFor() external view returns (uint256) {
        return clock.pausedFor;
    }
}
