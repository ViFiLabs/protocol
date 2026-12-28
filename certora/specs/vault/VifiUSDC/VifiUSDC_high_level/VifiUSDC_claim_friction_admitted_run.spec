// Entry file for the friction redemption reach over the vault's admitted start. Own file: that premise.

import "VifiUSDC_claim_friction.spec";
import "../VifiUSDC_state/VifiUSDC_valid_state_epoch_bound.spec";
import "../setup/core/VifiUSDC_admitted_start_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SCOPE: on this conf the keeper's mark books nothing, so each function prices on the NAV read before it.
override function onMarkVifiKeeperCVL(env e) {
}

// The scene's valid-state setup word for word, then the vault's admitted start, the open epoch's cutoff a day or more
// per epoch, each request and claim inside its epoch's totals and each open epoch's debt inside the obligation.
override function setupVifiUSDCValidState(env e) {
    setupVifiUSDC(e);
    requireVifiUSDCInvariants(e);
    requireVifiUSDCAdmittedStart(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    requireInvariant openEpochCutoffAtLeastOneDayPerEpoch(e);
    require(forall uint64 ep. forall address c. ghostVuClaimed256[ep][c] <= ghostVuEpochClaimedShares256[ep],
        "SAFE: each claim adds the same shares to the user's claim and its epoch's claimed total, and neither falls");
    require(forall uint64 ep. VU_EPOCH_OPEN_OBLIGATION(ep) <= ghostVuOutstandingObligation256,
        "SAFE: fulfillEpoch adds a priced epoch's whole obligation; only its deliveries and its close take it out");
}

// NOTE: The rule as written, over the setup above.
use rule rcVuARedemptionCanBePaidWhileTheFloatAbsorbsFriction;
