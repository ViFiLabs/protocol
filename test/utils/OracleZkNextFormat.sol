// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {OracleZkStorage} from "src/oracle/OracleZkStorage.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {UUPSLogic} from "src/utils/UUPSLogic.sol";

/// @dev Test-only later OracleZk logic that reads another proof format: abi.encode of the rate, the signed time and
/// the hash of the approved request. It keeps the stored requests, prints and gate of the logic it replaces
contract OracleZkNextFormat is OracleZkStorage, UUPSLogic {
    error OracleZkNextFormat__WrongRequest();

    constructor(address core) UUPSLogic(core, DataTypes.UpgradeKind.OracleZk) {}

    function publishRate(bytes32 currencyId, bytes calldata proof) external {
        (uint128 rate, uint64 publishedAt, bytes32 parametersHash) = abi.decode(proof, (uint128, uint64, bytes32));
        if (parametersHash != s_proofRequests[currencyId].parametersHash) revert OracleZkNextFormat__WrongRequest();
        s_prints[currencyId] = DataTypes.OraclePrint(rate, publishedAt, 0, uint32(publishedAt / 1 days));
        IOracleGate(s_gate).poke(currencyId);
    }

    function latestPrint(bytes32 currencyId) external view returns (uint256, uint64) {
        return (s_prints[currencyId].rate, s_prints[currencyId].publishedAt);
    }

    function proofRequests(bytes32 currencyId) external view returns (address, string memory, bytes32) {
        DataTypes.RateProofRequestParams storage request = s_proofRequests[currencyId];
        return (request.verifier, request.trustedUrlPrefix, request.parametersHash);
    }

    function gate() external view returns (address) {
        return s_gate;
    }
}
