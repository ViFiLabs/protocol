// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN} from "src/interfaces/IBaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Test-only registry for adapter unit tests that do not deploy the protocol core.
contract AdapterRegistryMock {
    uint256 internal immutable i_defaultGainBps;
    mapping(address => uint256) internal gains;
    mapping(address => bool) internal configured;

    constructor(uint256 _defaultGainBps) {
        i_defaultGainBps = _defaultGainBps;
    }

    function setGain(address venue, uint256 bps) external {
        gains[venue] = bps;
        configured[venue] = true;
    }

    function admissionParams(address venue) external view returns (DataTypes.AdmissionParams memory) {
        return DataTypes.AdmissionParams(
            type(uint256).max,
            configured[venue] ? gains[venue] : i_defaultGainBps,
            21 days,
            7 days,
            AYC_READ_GAS_MIN,
            AYC_WRITE_GAS_MIN
        );
    }
}
