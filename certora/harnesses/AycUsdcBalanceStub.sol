// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// Sits at the USDC's address in a scene, so a balance read the prover cannot resolve by its selector lands on code the
// spec answers from the token's ledger. Its own body never runs: the spec summarizes balanceOf, and the body reverts.
// The parameter carries the name the spec's entry gives it, since the prover merges the two by name.
contract AycUsdcBalanceStub {
    function balanceOf(address account) external pure returns (uint256) {
        revert();
    }
}
