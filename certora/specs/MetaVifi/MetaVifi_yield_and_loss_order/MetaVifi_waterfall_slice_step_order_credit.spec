// A gain step books no more than the gain it splits. Own file: its mulDiv keeps a running sum.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_step_order_credit_definitions.spec";

// PROVER: the same floor, bracketed by its two products, with the brackets summed over the step's shares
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
    ghostWfSplitGain = numerator;
    ghostWfSplitEscrows = ghostWfSplitEscrows + multiplier;
    ghostWfSplitShares = ghostWfSplitShares + result;
    require(!roundingUp => ghostWfSplitShares * denominator <= numerator * ghostWfSplitEscrows,
        "SAFE: the sum of the lower brackets so far; one step splits one gain by one total");
    return result;
}

// MV-HL-156e: one venue's gain step books no more than the gain it splits.
rule hlMvTheGainStepBooksNoMoreThanTheGainItSplits(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking)
{
    setupMvSplitCounters();
    require(MV_STEP_IDS_DISTINCT(), "SCOPE: distinct currency ids, the venue slice watermark rule's own premise");

    uint256 y;
    uint256 newAU;
    y, newAU = _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(y <= ghostWfSplitGain, "a gain step books no more than the gain it splits");
}
