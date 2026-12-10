// Saved copies of every persistent ghost the one-rate scene's CVL writes in a pull, put back between two runs from one
// saved state: a run at a saved storage restores no persistent ghost, and the basis mirror's load hook binds it.

persistent ghost mapping(address => mapping(address => mathint)) ghostSaTwoRunERC20Balances128;
persistent ghost mapping(address => mapping(address => mapping(address => mathint))) ghostSaTwoRunERC20Allowances256;
persistent ghost mapping(address => mathint) ghostSaTwoRunERC20TotalSupply256;
persistent ghost mapping(address => mapping(address => bool)) ghostSaTwoRunERC20AccountAccessed;
persistent ghost mathint ghostSaTwoRunAyPrincipal256;
persistent ghost mathint ghostSaTwoRunMathHits;
persistent ghost mapping(address => mathint) ghostSaTwoRunReentrancyGuardTransientReads;
persistent ghost mapping(address => mathint) ghostSaTwoRunReentrancyGuardTransientWrites;

// Takes the saved copy of every persistent ghost above, at the state the two runs start from.
function saveSaTwoRunGhostsCVL() {
    havoc ghostSaTwoRunERC20Balances128 assuming forall address k0. forall address k1.
        ghostSaTwoRunERC20Balances128@new[k0][k1] == ghostERC20Balances128[k0][k1];
    havoc ghostSaTwoRunERC20Allowances256 assuming forall address k0. forall address k1. forall address k2.
        ghostSaTwoRunERC20Allowances256@new[k0][k1][k2] == ghostERC20Allowances256[k0][k1][k2];
    havoc ghostSaTwoRunERC20TotalSupply256 assuming forall address k0.
        ghostSaTwoRunERC20TotalSupply256@new[k0] == ghostERC20TotalSupply256[k0];
    havoc ghostSaTwoRunERC20AccountAccessed assuming forall address k0. forall address k1.
        ghostSaTwoRunERC20AccountAccessed@new[k0][k1] == ghostERC20AccountAccessed[k0][k1];
    ghostSaTwoRunAyPrincipal256 = ghostAyPrincipal256;
    ghostSaTwoRunMathHits = ghostMathHits;
    havoc ghostSaTwoRunReentrancyGuardTransientReads assuming forall address k0.
        ghostSaTwoRunReentrancyGuardTransientReads@new[k0] == ghostReentrancyGuardTransientReads[k0];
    havoc ghostSaTwoRunReentrancyGuardTransientWrites assuming forall address k0.
        ghostSaTwoRunReentrancyGuardTransientWrites@new[k0] == ghostReentrancyGuardTransientWrites[k0];
}

// Puts every saved copy back, so the second run starts where the first did.
function putBackSaTwoRunGhostsCVL() {
    havoc ghostERC20Balances128 assuming forall address k0. forall address k1.
        ghostERC20Balances128@new[k0][k1] == ghostSaTwoRunERC20Balances128[k0][k1];
    havoc ghostERC20Allowances256 assuming forall address k0. forall address k1. forall address k2.
        ghostERC20Allowances256@new[k0][k1][k2] == ghostSaTwoRunERC20Allowances256[k0][k1][k2];
    havoc ghostERC20TotalSupply256 assuming forall address k0.
        ghostERC20TotalSupply256@new[k0] == ghostSaTwoRunERC20TotalSupply256[k0];
    havoc ghostERC20AccountAccessed assuming forall address k0. forall address k1.
        ghostERC20AccountAccessed@new[k0][k1] == ghostSaTwoRunERC20AccountAccessed[k0][k1];
    ghostAyPrincipal256 = ghostSaTwoRunAyPrincipal256;
    ghostMathHits = ghostSaTwoRunMathHits;
    havoc ghostReentrancyGuardTransientReads assuming forall address k0.
        ghostReentrancyGuardTransientReads@new[k0] == ghostSaTwoRunReentrancyGuardTransientReads[k0];
    havoc ghostReentrancyGuardTransientWrites assuming forall address k0.
        ghostReentrancyGuardTransientWrites@new[k0] == ghostSaTwoRunReentrancyGuardTransientWrites[k0];
}
