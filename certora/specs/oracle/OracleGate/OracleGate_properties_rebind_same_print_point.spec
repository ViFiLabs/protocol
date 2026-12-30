// A price a rebind drops, offered again, and one signed later, from the registration. Own file: its one start.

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

// OG-HL-29b: a price due at 13:00 that a rebind drops is refused at 12:40, and nothing waits again.
// UNSAFE: one currency, one price and one rebind; we lose other starts and a run of OracleZk taking the proof again
rule hlOgAWaitingPriceARebindDropsStaysRefused(env eStart, env eFirst, env eRebind, env eSecond,
    DataTypes.RateProofRequestParams request, DataTypes.RateProofRequestParams requestAgain) {
    setupOgAPriceBeforeARebind(eStart, eFirst, eRebind, eSecond, request, requestAgain);

    bool accepted1; uint256 rate1; DataTypes.RejectReason reason1;
    accepted1, rate1, reason1 = _OracleGate.poke(eFirst, ghostOgCurrencyId);
    mathint due1 = ghostOgPendingDeadline64;

    rebindOgAndPublishTheSamePriceAgain(eRebind, eSecond, requestAgain);

    bool accepted2; uint256 rate2; DataTypes.RejectReason reason2;
    accepted2, rate2, reason2 = _OracleGate.poke(eSecond, ghostOgCurrencyId);
    mathint floorAfter = _OracleGate.lastAcceptedPublishedAt(eSecond, ghostOgCurrencyId);

    assert(accepted1 && due1 == OG_REBIND_POINT_FIRST() + OG_ONE_HOUR(), "the price waits before the rebind");
    assert(!accepted2 && ghostOgPendingRate128 == 0 && ghostOgAcceptedRate128 == OG_NGN_GENESIS_RATE()
        && floorAfter == OG_REBIND_POINT_SIGNED(),
        "the dropped price is refused, nothing waits and its signed time stays the floor");
}

// --- reachability ---

// OG-RC-111: after a rebind drops a waiting price, a price signed later can be accepted.
// UNSAFE: one currency, one price and one rebind; we lose other starts and a run of OracleZk taking the new proof
rule rcOgAPriceSignedAfterARebindCanBeAccepted(env eStart, env eFirst, env eRebind, env eSecond,
    DataTypes.RateProofRequestParams request, DataTypes.RateProofRequestParams requestAgain) {
    setupOgAPriceBeforeARebind(eStart, eFirst, eRebind, eSecond, request, requestAgain);

    bool accepted1; uint256 rate1; DataTypes.RejectReason reason1;
    accepted1, rate1, reason1 = _OracleGate.poke(eFirst, ghostOgCurrencyId);

    rebindOgAndPublishAPriceSignedLater(eRebind, eSecond, requestAgain);
    mathint waitingAfterRebind = ghostOgPendingRate128;
    mathint floorAfterRebind = _OracleGate.lastAcceptedPublishedAt(eSecond, ghostOgCurrencyId);

    bool accepted2; uint256 rate2; DataTypes.RejectReason reason2;
    accepted2, rate2, reason2 = _OracleGate.poke(eSecond, ghostOgCurrencyId);

    satisfy(accepted1 && waitingAfterRebind == 0 && floorAfterRebind == OG_REBIND_POINT_SIGNED()
        && accepted2 && ghostOgPendingRate128 == OG_NGN_FIRST_PRICE()
        && ghostOgPendingPublishedAt64 == OG_REBIND_POINT_SIGNED_LATER()
        && ghostOgPendingDeadline64 == OG_REBIND_POINT_SECOND() + OG_ONE_HOUR(),
        "the rebind drops the price signed at 11:55, and the one signed at 12:35 is accepted at 12:40, due at 13:40");
}

// NOTE: in OG-HL-29a and OG-HL-29b no print is stored for the second poke, so they test the floor view. OG-HL-05a,
// OG-HL-05b test poke's own check, and OG-VT-19 covers any later rebind.
