// Gain cap, watermark part: its sum is the watermark's rise. Own file: a part run alone, mulDiv bracketed by its two products.

import "../MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order.spec";

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result;
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}

// MV-HL-180c: a gain step's returned sum is exactly how far its venue's watermark rises.
// NOTE: At loop bound 2 with mulDiv bracketed by its two products, which bind the quotient the shipped floor computes.
rule hlMvTheGainStepRaisesItsWatermarkByExactlyWhatItReturns(env e, address venue, uint256 live, uint256 aU,
    uint256 tU, uint256 gainBacking)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    require(MV_STEP_IDS_DISTINCT(), "SCOPE: distinct currency ids, the venue slice watermark rule's own premise");
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(venue);

    uint256 y;
    uint256 newAU;
    y, newAU = _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(_WaterfallMark.watermarkOf(venue) == watermarkBefore + y,
        "a gain step raises its venue's watermark by exactly the sum it returns");
}
