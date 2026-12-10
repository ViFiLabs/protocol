// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Reclaim} from "@reclaim/Reclaim.sol";

// ReclaimVerifierStub's verdict, counter and last claim, with the verifier's epoch: a free current epoch, and the
// epoch of the claim it was last asked to verify, so a rule can ask whether a publication rested on a claim of another
// epoch. OracleZk calls it by a low-level call and reads only whether it reverted, as it calls the real verifier.
contract ReclaimVerifierEpochStub {
    error ProofRefused(bytes32 identifier, uint32 timestampS);

    mapping(bytes32 identifier => mapping(uint32 timestampS => bool)) public refuses;

    uint256 public calls;
    bytes32 public lastIdentifier;
    uint32 public lastTimestampS;
    uint32 public lastEpoch;
    uint32 public currentEpoch;

    function verifyProof(Reclaim.Proof memory proof) external {
        bytes32 identifier = proof.signedClaim.claim.identifier;
        uint32 timestampS = proof.signedClaim.claim.timestampS;
        if (refuses[identifier][timestampS]) revert ProofRefused(identifier, timestampS);
        // Unchecked: the counter starts free in a rule's pre-state, and only the refusal flag may revert.
        unchecked {
            calls += 1;
        }
        lastIdentifier = identifier;
        lastTimestampS = timestampS;
        lastEpoch = proof.signedClaim.claim.epoch;
    }
}
