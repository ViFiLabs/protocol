// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifiRaiseHarness} from "./MetaVifiRaiseHarness.sol";
import {TerminationLibCloseCopy} from "./TerminationLibCloseCopy.sol";

// The raise slice with a termination run that writes: one entry flags a currency terminated and closes it through the
// copied close lines on the core's own books, so a later closing check of the same raise reads the moved books. The
// pull, the exercise and the rate lock that come before the close are not run; the holders' FT and the locked rate the
// close reads come as given. The harness adds no arithmetic of its own.
contract MetaVifiRaiseCloseHarness is MetaVifiRaiseHarness {
    constructor(
        address usdc_,
        address poolManager_,
        uint256 rrMax_,
        address governance_,
        uint256 pauseMax_,
        uint256 defendWindow_,
        uint256 defendCapBps_,
        TerminationParams memory termination_,
        address upgrader_,
        DataTypes.RampParams memory ramp_
    )
        MetaVifiRaiseHarness(
            usdc_, poolManager_, rrMax_, governance_, pauseMax_, defendWindow_, defendCapBps_, termination_, upgrader_,
            ramp_
        )
    { }

    // A termination run's last step on this scene: the flag, the locked rate and the close, the new float written back
    // as _runTermination writes terminate's.
    function sliceClose(bytes32 id, uint256 wF, uint256 lockedD) external returns (uint256 vaultTake) {
        DataTypes.Currency storage c = currencies[id];
        c.terminated = true;
        c.lockedD = lockedD;
        (vaultTake, aU) = TerminationLibCloseCopy.closeStep(c, wF, aU, lockedD);
    }
}
