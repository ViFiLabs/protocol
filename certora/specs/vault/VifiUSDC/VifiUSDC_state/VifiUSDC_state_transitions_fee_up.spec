// A newly priced epoch owes its shares at its price, rounded down, less the exit fee rounded up. Own file: its own definitions.

import "VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/pricing/VifiUSDC_fees_rounded_up_definitions.spec";

// An epoch's pricing restated for the fixed code: the obligation is the batch's gross less the exit fee rounded up.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-ST-06a: a newly priced epoch owes its shares at its price, rounded down, less the exit fee rounded up.
rule stVuPricedObligationIsTheBatchValueLessTheExitFeeRoundedUp(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint batch = ghostVuEpochSharesRequested256[ep];
    mathint exitFee = ghostVuExitFeeBps16;

    f(eFunc, args);

    mathint gross = batch * ghostVuEpochPE256[ep] / SHARE_PRICE_TO_USDC_VU_CVL();
    assert(!pricedBefore && ghostVuEpochFulfilled[ep]
        => ghostVuEpochObligation256[ep] == gross - VU_EXIT_FEE_ROUNDED_UP(gross, exitFee),
        "an epoch owes its batch at the struck price less the exit fee rounded up");
}
