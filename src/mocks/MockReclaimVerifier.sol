// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Reclaim} from "@reclaim/Reclaim.sol";

/// @notice A Reclaim verifier that accepts every proof. NOT FOR MAINNET: TESTNET ONLY.
/// @dev Reclaim has no verifier on Arc testnet. `OracleZk` treats a proof as valid when the verifier
/// call does not revert, so this mock never reverts. `OracleZk` still checks the proof request
/// itself: the provider, the parameters hash, the URL prefix, the rate and the timestamp.
contract MockReclaimVerifier {
    function verifyProof(Reclaim.Proof calldata) external pure {}
}
