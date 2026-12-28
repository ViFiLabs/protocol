// What a venue deposit costs the float, its rounding buffer included. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-26a: a venue deposit costs the float what its watermark leaves, plus the rounding buffer.
// NOTE: The watermark rises by at most the amount. The buffer is what the core's rounding reserve grows by. Where a
// loss takes the watermark to zero, the float pays at least that sum.
rule hlMvAVenueDepositCostsTheFloatItsRestAndTheBufferItAdds(env e, address venue, uint256 amount) {
    SETUP_MV(e, e);

    mathint markedBefore = ghostMvAycMarked256[venue];
    mathint floatBefore = ghostMvAU256;
    mathint reserveBefore = currentContract.ayc.roundingReserve;

    _MetaVifi.deployIdle(e, venue, amount);

    mathint rise = ghostMvAycMarked256[venue] - markedBefore;
    mathint buffer = currentContract.ayc.roundingReserve - reserveBefore;
    mathint cost = floatBefore - ghostMvAU256;
    assert(rise <= to_mathint(amount) && cost >= amount - rise + buffer
        && (ghostMvAycMarked256[venue] > 0 => cost == amount - rise + buffer),
        "the watermark rises at most the amount and the float pays the rest and the buffer");
}

// MV-RC-275: a venue deposit can cost the float one unit past what its watermark leaves.
// NOTE: The start is free, so the example's figures are not a real deposit. A real case is the first deposit into
// a second venue.
rule rcMvAVenueDepositCanTakeABufferUnitFromTheFloat(env e, address venue, uint256 amount) {
    SETUP_MV(e, e);

    mathint markedBefore = ghostMvAycMarked256[venue];
    mathint floatBefore = ghostMvAU256;

    _MetaVifi.deployIdle(e, venue, amount);

    mathint rise = ghostMvAycMarked256[venue] - markedBefore;
    satisfy(ghostMvAycMarked256[venue] > 0 && floatBefore - ghostMvAU256 == amount - rise + 1,
        "the float pays the rest of the deposit and one raw unit for the buffer");
}
