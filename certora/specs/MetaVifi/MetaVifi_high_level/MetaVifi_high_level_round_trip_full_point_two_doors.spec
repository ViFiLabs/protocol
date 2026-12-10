import "MetaVifi_high_level_round_trip_full_point.spec";

// --- high_level ---

// MV-HL-71a: a conversion right after a contraction of one FT moves at most the prior excess.
// NOTE: At one point at loop bound 1: one FT exact in, then the conversion.
rule hlMvAConversionAfterAContractionMovesAtMostThePriorExcess(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    requireTheRoundTripsFullPoint(e, id, amount, recipient, data);
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint priorExcess = mvConvertibleExcess();

    _MetaVifi.contraction(e, id, amount, recipient, data);
    mvContractionAnswersAtTheFullPoint(e, recipient, 47578200681319834, 716000000000000,
        645843187052842777622979485864, 41966);
    _MetaVifi.convertExcessHeadroom(e, id);

    assert(ghostMvOneCurrencyHU256 <= hubBefore + priorExcess,
        "the hub gains at most the escrow the cap left free before the exit");
}

// --- reachability ---

// MV-RC-81a: a conversion right after a contraction of one FT can exceed the prior excess.
// NOTE: At one point at loop bound 1: one FT exact in, then the conversion.
rule rcMvAConversionAfterAContractionCanExceedThePriorExcess(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    requireTheRoundTripsFullPoint(e, id, amount, recipient, data);
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint priorExcess = mvConvertibleExcess();

    _MetaVifi.contraction(e, id, amount, recipient, data);
    mvContractionAnswersAtTheFullPoint(e, recipient, 47578200681319834, 716000000000000,
        645843187052842777622979485864, 41966);
    _MetaVifi.convertExcessHeadroom(e, id);

    satisfy(ghostMvOneCurrencyHU256 > hubBefore + priorExcess,
        "the conversion can hand the hub escrow the cap held before the exit");
}
