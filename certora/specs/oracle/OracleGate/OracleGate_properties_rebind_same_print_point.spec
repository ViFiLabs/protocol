// One price accepted before and after a rebind, from the registration. Own file: its first rule is expected to fail.

import "setup/OracleGate_rebind_same_print_point_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- high_level ---

// OG-HL-29a: from one registration, poke never accepts a print again after a rebind.
// UNSAFE: one currency, one price and one rebind; we lose other starts and a run of OracleZk taking the proof again
rule hlOgAPrintIsNotAcceptedAgainAfterARebindFromOneRegistration(env eStart, env eFirst, env eRebind, env eSecond,
    DataTypes.RateProofRequestParams request, DataTypes.RateProofRequestParams requestAgain) {
    setupOgAPriceBeforeARebind(eStart, eFirst, eRebind, eSecond, request, requestAgain);

    bool accepted1; uint256 rate1; DataTypes.RejectReason reason1;
    accepted1, rate1, reason1 = _OracleGate.poke(eFirst, ghostOgCurrencyId);
    mathint signedTime1 = _OracleGate.lastAcceptedPublishedAt(eFirst, ghostOgCurrencyId);

    rebindOgAndPublishTheSamePriceAgain(eRebind, eSecond, requestAgain);

    bool accepted2; uint256 rate2; DataTypes.RejectReason reason2;
    accepted2, rate2, reason2 = _OracleGate.poke(eSecond, ghostOgCurrencyId);
    mathint signedTime2 = _OracleGate.lastAcceptedPublishedAt(eSecond, ghostOgCurrencyId);

    assert(accepted1 && accepted2 => signedTime2 != signedTime1,
        "a print accepted before the rebind is not accepted again after it");
}

// --- reachability ---

// OG-RC-111: a price due at 13:00 can be accepted again after a rebind, due at 13:40.
// UNSAFE: one currency, one price and one rebind; we lose other starts and a run of OracleZk taking the proof again
rule rcOgAWaitingPriceCanBeAcceptedAgainAndGoLiveLater(env eStart, env eFirst, env eRebind, env eSecond,
    DataTypes.RateProofRequestParams request, DataTypes.RateProofRequestParams requestAgain) {
    setupOgAPriceBeforeARebind(eStart, eFirst, eRebind, eSecond, request, requestAgain);

    bool accepted1; uint256 rate1; DataTypes.RejectReason reason1;
    accepted1, rate1, reason1 = _OracleGate.poke(eFirst, ghostOgCurrencyId);
    mathint due1 = ghostOgPendingDeadline64;

    rebindOgAndPublishTheSamePriceAgain(eRebind, eSecond, requestAgain);
    mathint waitingAfterRebind = ghostOgPendingRate128;

    bool accepted2; uint256 rate2; DataTypes.RejectReason reason2;
    accepted2, rate2, reason2 = _OracleGate.poke(eSecond, ghostOgCurrencyId);

    satisfy(accepted1 && accepted2 && waitingAfterRebind == 0
        && ghostOgPendingRate128 == OG_NGN_FIRST_PRICE() && ghostOgPendingPublishedAt64 == OG_REBIND_POINT_SIGNED()
        && due1 == OG_REBIND_POINT_FIRST() + OG_ONE_HOUR()
        && ghostOgPendingDeadline64 == OG_REBIND_POINT_SECOND() + OG_ONE_HOUR(),
        "the rebind drops the waiting price, and the same price waits again with a deadline 40 minutes later");
}
