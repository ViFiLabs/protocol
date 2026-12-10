// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Claims} from "@reclaim/Claims.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";

// Stateless scene helper, never deployed: builds the proof bytes publishRate decodes, so a rule can bind
// behaviour to the provider, the parameters, the context and the signed timestamp.
contract OracleZkProofEncoder {
    // Flattened because the proof nests a bytes array that a CVL struct value does not carry; one signature
    // suffices, since the verifier the proof goes to passes or reverts whatever it holds.
    function encodeProof(
        string memory provider,
        string memory parameters,
        string memory context,
        bytes32 identifier,
        address owner,
        uint32 timestampS,
        uint32 epoch,
        bytes memory signature
    ) external pure returns (bytes memory) {
        bytes[] memory signatures = new bytes[](1);
        signatures[0] = signature;
        Reclaim.Proof memory proof = Reclaim.Proof({
            claimInfo: Claims.ClaimInfo({provider: provider, parameters: parameters, context: context}),
            signedClaim: Claims.SignedClaim({
                claim: Claims.CompleteClaimData({
                    identifier: identifier, owner: owner, timestampS: timestampS, epoch: epoch
                }),
                signatures: signatures
            })
        });
        return abi.encode(proof);
    }

    // CVL cannot hash a string; publishRate compares this hash with the bound parametersHash.
    function hashString(string memory value) external pure returns (bytes32) {
        return keccak256(bytes(value));
    }

    // CVL cannot compare a string with a literal; publishRate accepts only the provider "http".
    function isHttp(string memory value) external pure returns (bool) {
        bytes memory b = bytes(value);
        return b.length == 4 && b[0] == "h" && b[1] == "t" && b[2] == "t" && b[3] == "p";
    }
}
