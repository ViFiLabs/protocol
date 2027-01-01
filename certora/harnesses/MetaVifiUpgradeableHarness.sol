// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

// The base of every core harness. The deployed core is a proxy that runs initialize once over the logic contract's
// code; a harness is one contract, so its constructor writes what initialize writes.
// initialize writes the ramp through the external AycLib.initRamp. The prover does not resolve that call from a
// constructor and then loses every storage value, so the constructor here repeats the library's refusal and write.
// certora/munged/check_ramp_copy.py fails when the two differ.
// SAFE: the harness's initializer word stays at the disabled value where the proxy's holds 1; only initialize reads
// it, and every scene of a core harness leaves initialize out.
// The views stand for getters the core no longer has; each returns the storage or the immutable as it is.
abstract contract MetaVifiUpgradeableHarness is MetaVifi {
    // AycLib's compiled ramp bounds, which a contract outside the library cannot read
    uint256 private constant RAMP_INITIAL_MAX_BPS = 500;
    uint256 private constant RAMP_STEP_MAX_BPS = 500;
    uint256 private constant RAMP_CEILING_MAX_BPS = 4_000;
    uint256 private constant RAMP_WINDOW_MIN = 1 days;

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
        MetaVifi(
            usdc_, poolManager_, rrMax_, governance_, pauseMax_, defendWindow_, defendCapBps_, termination_, upgrader_
        )
    {
        if (
            ramp_.initialBps == 0 || ramp_.initialBps > RAMP_INITIAL_MAX_BPS || ramp_.stepBps == 0
                || ramp_.stepBps > RAMP_STEP_MAX_BPS || ramp_.ceilingBps < ramp_.initialBps
                || ramp_.ceilingBps > RAMP_CEILING_MAX_BPS || ramp_.window < RAMP_WINDOW_MIN
        ) {
            revert Errors.AYC__RampOutOfRange(ramp_.initialBps, ramp_.stepBps, ramp_.ceilingBps, ramp_.window);
        }
        ayc.ramp = ramp_;
    }

    function rrMax() external view returns (uint256) {
        return i_rrMax;
    }

    function pauseMax() external view returns (uint256) {
        return i_pauseMax;
    }

    function defendCapBps() external view returns (uint256) {
        return i_defendCapBps;
    }

    function defendWindow() external view returns (uint256) {
        return i_defendWindow;
    }

    function pendingLossWindow() external view returns (uint256) {
        return i_pendingLossWindow;
    }

    function silentSince(address venue) external view returns (uint256) {
        return ayc.silentSince[venue];
    }

    function thetaBreachedAtOf(bytes32 id) external view returns (uint256) {
        return thetaClockOf[id].breachedAt;
    }

    function otc(bytes32 ccy) external view returns (DataTypes.OtcState memory) {
        return otcOf[ccy];
    }

    function otcSnapshot(bytes32 ccy) external view returns (DataTypes.OtcSnapshot memory) {
        return OtcLib.snapshotOf(ccy);
    }

    // The three below carry a View suffix: the core keeps an internal variable under the bare name.
    function depthNextAtView() external view returns (uint256) {
        return depthNextAt;
    }

    function genesisDOfView(bytes32 id) external view returns (uint256) {
        return genesisDOf[id];
    }

    function pendingLossSinceView() external view returns (uint256) {
        return pendingLossSince;
    }
}
