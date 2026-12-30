// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { DataTypes } from "src/utils/DataTypes.sol";
import { OtcLib } from "src/lib/OtcLib.sol";
import { MetaVifiHarness as MetaVifiHarnessBase } from "../MetaVifiHarness.sol";

// The core's harness with one more read, the desk's running totals of a currency, so a start can pin them. The
// contract keeps the name MetaVifiHarness, so the scene's specs read it unchanged; a conf lists this file or the
// original, never both.
contract MetaVifiHarness is MetaVifiHarnessBase {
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
        MetaVifiHarnessBase(
            usdc_, poolManager_, rrMax_, governance_, pauseMax_, defendWindow_, defendCapBps_, termination_, upgrader_,
            ramp_
        )
    { }

    // The net fiat the desk sold and the net USDC its fills booked, from OtcLib's own namespaced slot.
    function deskTotalsOf(bytes32 id) external view returns (DataTypes.OtcNet memory) {
        OtcLib.OtcStorage storage $;
        bytes32 location = OtcLib.OTC_STORAGE_LOCATION;
        assembly {
            $.slot := location
        }
        return $.netOf[id];
    }
}
