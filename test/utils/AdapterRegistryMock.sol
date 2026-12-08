// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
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

    function gainCeilingBps(address venue) external view returns (uint256) {
        return configured[venue] ? gains[venue] : i_defaultGainBps;
    }

    function admissionParams(address venue) external view returns (DataTypes.AdmissionParams memory) {
        return DataTypes.AdmissionParams(
            type(uint256).max,
            configured[venue] ? gains[venue] : i_defaultGainBps,
            TEST_GAIN_RATE_BPS,
            21 days,
            7 days,
            TEST_READ_GAS,
            TEST_WRITE_GAS
        );
    }
}
