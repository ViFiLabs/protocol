// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Reclaim} from "@reclaim/Reclaim.sol";

// Stateless scene helper, never deployed: reads the fields publishRate decodes from a proof's bytes, decoded from
// calldata as publishRate decodes them, and answers in value types, so no decoded string passes back through CVL.
contract OracleZkProofDecoder {
    // Whether the proof's provider is the four bytes of http, the comparison the patched publishRate makes.
    function isHttpProvider(bytes calldata proof) external pure returns (bool) {
        bytes memory b = bytes(abi.decode(proof, (Reclaim.Proof)).claimInfo.provider);
        return b.length == 4 && b[0] == "h" && b[1] == "t" && b[2] == "t" && b[3] == "p";
    }

    function providerLength(bytes calldata proof) external pure returns (uint256) {
        return bytes(abi.decode(proof, (Reclaim.Proof)).claimInfo.provider).length;
    }

    // The hash publishRate compares with the bound parametersHash.
    function parametersHash(bytes calldata proof) external pure returns (bytes32) {
        return keccak256(bytes(abi.decode(proof, (Reclaim.Proof)).claimInfo.parameters));
    }

    function decodeTimestamp(bytes calldata proof) external pure returns (uint32) {
        return abi.decode(proof, (Reclaim.Proof)).signedClaim.claim.timestampS;
    }

    // The epoch the claim names, which the fixed publishRate compares with the verifier's current epoch.
    function decodeEpoch(bytes calldata proof) external pure returns (uint32) {
        return abi.decode(proof, (Reclaim.Proof)).signedClaim.claim.epoch;
    }
}
