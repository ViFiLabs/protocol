// Whether a call that closes an epoch has delivered all the USDC the epoch was funded. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- high_level ---

// VU-HL-55: a call that closes an epoch leaves none of the USDC the epoch was funded undelivered.
// NOTE: What a closing returns to the core is the funded USDC its claims did not deliver.
rule hlVuAClosedEpochHasDeliveredAllItWasFunded(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    bool openBefore = ghostVuEpochClaimedShares256[ep] != ghostVuEpochSharesRequested256[ep];

    f(e, args);

    bool closes = openBefore && ghostVuEpochClaimedShares256[ep] == ghostVuEpochSharesRequested256[ep];
    assert(closes => ghostVuEpochDelivered256[ep] == ghostVuEpochPaid256[ep],
        "an epoch closes only once its claimants have been delivered all it was funded");
}
