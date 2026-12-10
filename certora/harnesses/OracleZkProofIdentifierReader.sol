// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Reclaim} from "@reclaim/Reclaim.sol";

// Stateless scene helper, never deployed: reads the claim identifier the verifier keys its verdict by, decoded from a
// proof's bytes as publishRate decodes them, in a value type, beside the shared decoder's provider, parameters and time.
contract OracleZkProofIdentifierReader {
    function decodeIdentifier(bytes calldata proof) external pure returns (bytes32) {
        return abi.decode(proof, (Reclaim.Proof)).signedClaim.claim.identifier;
    }
}
