// Entry file for the open epoch's cutoff bound, the joint setup in every preserved block. Own file: each run verifies one entry file.

import "VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../../vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state_epoch_bound.spec";

// The vault's invariants step from the joint floor: the vault, the core real, its registry and its neighbours.
override function SETUP_VU(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupVifiUSDCLinkedMetaVifi(e);
    requireInvariant usdcImmutablesAgree();
    requireInvariant assetIsNonzero();
}

// UM-VS-09: a linked vault's open-epoch cutoff is at least one day times the epoch's number.
// NOTE: Proved over three runs: the base case and every door but two on one, the deposit and mint doors on their own.
use invariant openEpochCutoffAtLeastOneDayPerEpoch;
