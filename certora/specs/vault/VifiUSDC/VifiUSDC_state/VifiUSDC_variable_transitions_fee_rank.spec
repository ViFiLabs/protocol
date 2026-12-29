// A fee booking books nothing while the settlement epoch is priced and short. Own file: it watches the booking.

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

// The first fee booking a call asks of the core: whether the settlement epoch was then priced and short, and the
// amounts asked and booked.
persistent ghost bool ghostVuFeeRankSeen;
persistent ghost bool ghostVuFeeRankShort;
persistent ghost mathint ghostVuFeeRankAsked256;
persistent ghost mathint ghostVuFeeRankBooked256;

// Whether the settlement epoch is priced and still short of its obligation.
definition VU_FEE_RANK_SETTLEMENT_SHORT() returns bool =
    ghostVuEpochFulfilled[require_uint64(ghostVuSettlementEpoch64)]
    && ghostVuEpochPaid256[require_uint64(ghostVuSettlementEpoch64)]
        < ghostVuEpochObligation256[require_uint64(ghostVuSettlementEpoch64)];

// The core model's fee booking, as written, after noting the first ask of the call.
override function mvAccrueManagerFeeCVL(uint256 amount) returns uint256 {
    mathint booked = to_mathint(amount) < MV_CVL_UNRESERVED_FLOAT() ? to_mathint(amount) : MV_CVL_UNRESERVED_FLOAT();
    if (!ghostVuFeeRankSeen) {
        ghostVuFeeRankSeen = true;
        ghostVuFeeRankShort = VU_FEE_RANK_SETTLEMENT_SHORT();
        ghostVuFeeRankAsked256 = amount;
        ghostVuFeeRankBooked256 = booked;
    }
    ghostMvCvlAU256 = ghostMvCvlAU256 - booked;
    ghostMvCvlTU256 = ghostMvCvlTU256 + booked;
    return require_uint256(booked);
}

// --- variable_transitions ---

// VU-VT-28: no fee is booked while the settlement epoch is priced and short of its debt.
rule vtVuAFeeBooksNothingWhileTheSettlementEpochIsShort(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);
    requireInvariant pricedEpochIsNotPastSettlement(e);

    ghostVuFeeRankSeen = false;
    ghostVuFeeRankShort = false;
    ghostVuFeeRankAsked256 = 0;
    ghostVuFeeRankBooked256 = 0;

    f(eFunc, args);

    assert(ghostVuFeeRankSeen && ghostVuFeeRankShort => ghostVuFeeRankBooked256 == 0,
        "a fee waits while redeemers are owed float");
}

// --- reachability ---

// VU-RC-59: a funding call can leave a fee waiting behind a settlement epoch still short.
rule rcVuAFundingCallLeavesAFeeWaitingBehindAShortEpoch(env e) {
    setupVifiUSDCValidState(e);

    ghostVuFeeRankSeen = false;
    ghostVuFeeRankShort = false;
    ghostVuFeeRankAsked256 = 0;
    ghostVuFeeRankBooked256 = 0;

    fund(e);

    satisfy(ghostVuFeeRankSeen && ghostVuFeeRankShort && ghostVuFeeRankAsked256 > 0 && ghostVuFeeRankBooked256 == 0,
        "a fee waits behind a short epoch");
}
