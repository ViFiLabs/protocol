// Each live currency gets its floored share of a gain step. Own file: by topic only; it could join waterfall_slice_backing_part.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_step_order_definitions.spec";

methods {
    // SAFE: a free allowance per call covers every value the real one takes; the rule reads the split, not the cap
    function AycLib.gainAllowance(address, uint256, uint256, uint256, uint256) internal returns (uint256)
        => wfGainAllowanceCVL();
}

// The gain allowance the step capped its gain with, one free value per call, kept for the rule to read.
ghost uint256 ghostWfGainAllowance;

function wfGainAllowanceCVL() returns uint256 {
    uint256 allowance;
    ghostWfGainAllowance = allowance;
    return allowance;
}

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

// The escrow of the live currencies among the distinct ids of the first three registry slots: the total a step splits
// by.
function mvStepLiveEscrow() returns mathint {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    mathint e0 = (n > 0 && !_WaterfallMark.isTerminated(c0)) ? mvWaterfallBooksOf(c0) : 0;
    mathint e1 = (n > 1 && c1 != c0 && !_WaterfallMark.isTerminated(c1)) ? mvWaterfallBooksOf(c1) : 0;
    mathint e2 = (n > 2 && c2 != c0 && c2 != c1 && !_WaterfallMark.isTerminated(c2)) ? mvWaterfallBooksOf(c2) : 0;
    return e0 + e1 + e2;
}

// MV-HL-201: each live currency gets its floored escrow share of a gain step, over distinct currencies.
rule hlMvTheGainStepSplitsInProportionToEscrow(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking, uint256 k)
{
    bool distinct = MV_STEP_IDS_DISTINCT();
    bytes32 c = _WaterfallMark.currencyAt(k);
    bool listedLive = k < _WaterfallMark.currencyCount() && !_WaterfallMark.isTerminated(c);
    mathint escrow = mvWaterfallBooksOf(c);
    mathint liveTotal = mvStepLiveEscrow();
    mathint booked = mvWaterfallBooks(aU) + tU;
    mathint rise = live - _WaterfallMark.watermarkOf(venue);
    mathint escrowedBefore = _WaterfallMark.escrowOf(c);

    uint256 y;
    uint256 newAU;
    y, newAU = _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    mathint slack = gainBacking > booked ? gainBacking - booked : 0;
    mathint uncapped = rise < slack ? rise : slack;
    mathint gain = uncapped < ghostWfGainAllowance ? uncapped : ghostWfGainAllowance;
    mathint credited = _WaterfallMark.escrowOf(c) - escrowedBefore;
    assert(distinct && listedLive && liveTotal > 0
        => credited * liveTotal <= gain * escrow && gain * escrow < (credited + 1) * liveTotal,
        "each live escrow rises by exactly its floored share of the gain");
}

