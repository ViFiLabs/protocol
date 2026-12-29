// Entry file for the vault's invariants, the joint setup in every preserved block. Own file: each run verifies one entry file.

import "VifiUSDC_LinkedMetaVifi_valid_state.spec";

// The vault's invariants step from the joint floor: the vault, the core real, its registry and its neighbours.
override function SETUP_VU(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupVifiUSDCLinkedMetaVifi(e);
    requireInvariant usdcImmutablesAgree();
    requireInvariant assetIsNonzero();
}

// UM-VS-01: with the vault linked to the protocol, no epoch is reserved more than it owes.
// NOTE: Proved over three runs: the base case and fourteen doors on one, the deposit and mint doors on their own.
use invariant epochFundingAtMostItsObligation;

// UM-VS-02: a linked vault's epoch open for requests is never below the first.
// NOTE: Proved over three runs: the base case and fourteen doors on one, the deposit and mint doors on their own.
use invariant epochIndexAtLeastOne;

// UM-VS-03: with the vault linked to the protocol, the settlement epoch is never below the first.
use invariant settlementEpochAtLeastOne;

// UM-VS-04: a linked vault's USDC token is the asset it was built over.
use invariant usdcImmutablesAgree;

// UM-VS-05: with the vault linked to the protocol, its asset is a nonzero address.
use invariant assetIsNonzero;
