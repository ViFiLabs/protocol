// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Reclaim} from "@reclaim/Reclaim.sol";

// Stands in for the Reclaim verifier a currency's request names: OracleZk calls it by a low-level call and reads
// only whether it reverted, so the verdict has to be a Solidity revert its caller observes. The verdict is a free
// flag per claim identifier and signed time, the two claim fields the proof encoder takes, so a rule names the
// refused proof directly; two publications of one currency never share the pair, since the stamp strictly
// increases. The counter and the last claim record that the verifier was asked.
contract ReclaimVerifierStub {
    error ProofRefused(bytes32 identifier, uint32 timestampS);

    mapping(bytes32 identifier => mapping(uint32 timestampS => bool)) public refuses;

    uint256 public calls;
    bytes32 public lastIdentifier;
    uint32 public lastTimestampS;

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
    }
}
