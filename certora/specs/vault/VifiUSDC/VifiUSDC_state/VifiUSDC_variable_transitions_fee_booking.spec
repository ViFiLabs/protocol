// A fee booking asks the core for the whole queue and keeps only what it did not book. Own file: it watches the ask.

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

// The first fee booking a call asks of the core: what it asked, the vault's queue then, and what the core booked.
persistent ghost bool ghostVuFeeAskSeen;
persistent ghost mathint ghostVuFeeAskAmount256;
persistent ghost mathint ghostVuFeeAskQueue256;
persistent ghost mathint ghostVuFeeAskBooked256;

// The core model's fee booking, as written, after noting the first ask of the call.
override function mvAccrueManagerFeeCVL(uint256 amount) returns uint256 {
    mathint booked = to_mathint(amount) < MV_CVL_UNRESERVED_FLOAT() ? to_mathint(amount) : MV_CVL_UNRESERVED_FLOAT();
    if (!ghostVuFeeAskSeen) {
        ghostVuFeeAskSeen = true;
        ghostVuFeeAskAmount256 = amount;
        ghostVuFeeAskQueue256 = ghostVuPendingFees256;
        ghostVuFeeAskBooked256 = booked;
    }
    ghostMvCvlAU256 = ghostMvCvlAU256 - booked;
    ghostMvCvlTU256 = ghostMvCvlTU256 + booked;
    return require_uint256(booked);
}

// --- variable_transitions ---

// VU-VT-27: a fee booking asks for the whole queue, keeps the unbooked part, and the purse gains the rest.
rule vtVuAFeeBookingAsksForTheWholeQueueAndKeepsTheRest(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint purseBefore = ghostMvCvlTU256;
    ghostVuFeeAskSeen = false;
    ghostVuFeeAskAmount256 = 0;
    ghostVuFeeAskQueue256 = 0;
    ghostVuFeeAskBooked256 = 0;

    f(eFunc, args);

    assert(ghostVuFeeAskSeen => ghostVuFeeAskAmount256 == ghostVuFeeAskQueue256
        && ghostVuPendingFees256 == ghostVuFeeAskQueue256 - ghostVuFeeAskBooked256
        && ghostMvCvlTU256 - purseBefore == ghostVuFeeAskBooked256, "a booking clears from the queue what it books");
}

// --- reachability ---

// VU-RC-58: a funding call can book part of the fee queue and leave a nonzero part queued.
rule rcVuAFundingCallBooksPartOfTheFeeQueue(env e) {
    setupVifiUSDCValidState(e);

    mathint purseBefore = ghostMvCvlTU256;
    ghostVuFeeAskSeen = false;
    ghostVuFeeAskAmount256 = 0;
    ghostVuFeeAskQueue256 = 0;
    ghostVuFeeAskBooked256 = 0;

    fund(e);

    satisfy(ghostVuFeeAskSeen && ghostVuFeeAskBooked256 > 0 && ghostVuPendingFees256 > 0
        && ghostMvCvlTU256 - purseBefore == ghostVuFeeAskBooked256, "a funding call books part of the queue");
}
