// An epoch's price and obligation move only when it is priced, its funding only by new reserve in that call. Own file: by topic only.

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

// --- variable_transitions ---

// VU-VT-24: outside an upgrade, an epoch's price and obligation move only in the call that prices it.
rule vtVuAnEpochsPriceAndObligationMoveOnlyAsItIsPriced(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint priceBefore = ghostVuEpochPE256[ep];
    mathint obligationBefore = ghostVuEpochObligation256[ep];

    f(eFunc, args);

    assert(ghostVuEpochPE256[ep] != priceBefore || ghostVuEpochObligation256[ep] != obligationBefore
        => !pricedBefore && ghostVuEpochFulfilled[ep], "the strike's two figures are written by the call that strikes");
}

// VU-VT-25: outside an upgrade, an epoch's funding rises only by the USDC the core newly reserves in that call.
rule vtVuAnEpochsPaidRisesOnlyByTheCoresNewReservation(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);
    requireInvariant pricedEpochIsNotPastSettlement(e);

    mathint paidBefore = ghostVuEpochPaid256[ep];
    mathint reservedBefore = ghostMvCvlAResU256;

    f(eFunc, args);

    mathint rise = ghostVuEpochPaid256[ep] - paidBefore;
    assert(rise > 0 => rise == ghostMvCvlAResU256 - reservedBefore,
        "funding is the one way into an epoch's paid, dollar for dollar with the core's reservation");
}
