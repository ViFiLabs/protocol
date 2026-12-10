// A contraction never lowers headroom, whole and with the OTC desk off and on. Own file: keeps the family spec as is.

import "MetaVifi_high_level.spec";

// MV-HL-04: a contraction never lowers headroom.
// NOTE: Read at loop bound 8; its reach is the run's own vacuity check. The two legs below split it by the desk.
rule hlMvContractionNeverLowersHeadroom(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);

    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint headroomAfter = MV_HEADROOM();
    assert(headroomAfter >= headroomBefore, "an exit never takes from the vault's headroom");
}

// MV-HL-04c: with the OTC desk off, a contraction never lowers headroom.
// NOTE: MV-HL-04's leg with the desk off: no reverse fill, so no clip runs; loop bound 2 walks fund's two venues.
rule hlMvContractionWithTheDeskOffNeverLowersHeadroom(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk off, so the exit takes no reverse fill");

    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint headroomAfter = MV_HEADROOM();
    assert(headroomAfter >= headroomBefore, "an exit never takes from the vault's headroom");
}

// MV-HL-04d: with the OTC desk on, a contraction never lowers headroom.
// NOTE: MV-HL-04's leg with the desk on, at loop bound 8: every pass of a reverse fill's clip and top search.
rule hlMvContractionWithTheDeskOnNeverLowersHeadroom(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 != 0 || ghostMvOneOtcPRev128 != 0,
        "SCOPE: the OTC desk on, so the exit may take a reverse fill");

    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint headroomAfter = MV_HEADROOM();
    assert(headroomAfter >= headroomBefore, "an exit never takes from the vault's headroom");
}
