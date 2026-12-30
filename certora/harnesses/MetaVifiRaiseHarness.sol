// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";

// The core's forced realization on a scene of its own: two entries forward to the raise and to one forced termination
// unchanged, past the keeper and reentrancy gates of realizeForLoss, and two reads of the registry; the storage is the
// core's, left free, so the harness adds no arithmetic and no storage of its own.
contract MetaVifiRaiseHarness is MetaVifiHarness {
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
        MetaVifiHarness(
            usdc_, poolManager_, rrMax_, governance_, pauseMax_, defendWindow_, defendCapBps_, termination_, upgrader_,
            ramp_
        )
    { }

    // The body realizeForLoss and the mark's escalation share.
    function raise() external returns (uint256 realized, uint256 unmet) {
        return _raise();
    }

    // The closing check the raise runs on every currency at its end. The raise and this check now live in
    // TerminationLib, where _forceTermination is private; this is its body for one currency over the core's own
    // _impairmentResidual and _runTermination, which read and write the books the library's copy reads through ctx.
    function forceTermination(bytes32 id) external {
        if (currencies[id].terminated) return;
        (uint256 residual, uint256 vaultClaim) = _impairmentResidual();
        if (residual <= vaultClaim) return;
        _runTermination(id);
    }

    // Zero past the end of the registry, so a read of an empty slot never reverts.
    function currencyAt(uint256 i) external view returns (bytes32) {
        return i < currencyIds.length ? currencyIds[i] : bytes32(0);
    }

    function isTerminated(bytes32 id) external view returns (bool) {
        return currencies[id].terminated;
    }
}
