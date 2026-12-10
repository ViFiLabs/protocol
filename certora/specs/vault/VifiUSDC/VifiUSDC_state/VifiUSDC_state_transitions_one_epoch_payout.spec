// No call pays USDC out of two epochs. Own file: by topic only.

import "VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- state_transitions ---

// VU-ST-16: no call pays USDC out of two epochs.
// NOTE: Only the payout is read: a claim may still discharge the passed requests that cannot pay.
rule stVuNoCallPaysOutOfTwoEpochs(env e, method f, calldataarg args, uint64 epA, uint64 epB)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint paidOutA = ghostVuEpochDelivered256[epA];
    mathint paidOutB = ghostVuEpochDelivered256[epB];

    f(eFunc, args);

    assert(epA != epB => ghostVuEpochDelivered256[epA] == paidOutA || ghostVuEpochDelivered256[epB] == paidOutB,
        "a single call's payout comes out of one epoch's funding");
}
