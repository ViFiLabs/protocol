// The desk's fill against the same expansion without the desk, at one point. Own file: that point and its two cuts.

import "../setup/otc/MetaVifi_desk_opening_price_point_definitions.spec";

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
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

// --- high_level ---

// MV-HL-56b: at one point, a desk fill at the block's opening price beats the expansion alone.
// NOTE: The point: one USDC exact in, the config's 20 bps fee and genesis fields, 1000 FT parked.
rule hlMvADeskFillAtTheOpeningPriceGivesAtLeastTheVarqLegsFtAtOnePoint(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMvDeskOpeningPricePoint(e, id, amount, 697724999999999999999, recipient, data);

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    mvDeskPointPoolPaysItsCurve();
    assert(ghostMvOneCurrencyHU256 > 0 => to_mathint(ftOut) > MV_DESK_POINT_FT_ALONE(),
        "an expansion the desk fills gives more FT than it gives without the desk");
}

// --- reachability ---

// MV-RC-281: at one point, the desk can partly fill an expansion.
rule rcMvTheDeskCanPartlyFillAnExpansionAtOnePoint(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMvDeskOpeningPricePoint(e, id, amount, 697724999999999999999, recipient, data);

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mvDeskPointPoolPaysItsCurve();
    mathint rtIn;
    mathint swapFt;
    rtIn, swapFt = mvDeskPointSwap();
    satisfy(ghostMvOneCurrencyHU256 == 364232 && rtIn == 633767000000000000,
        "the desk takes part of the USDC into the hub and the rest mints and sells RT");
}

// MV-RC-56b: at one point, an expansion with the desk shut gives the VARQ leg's FT.
rule rcMvAnExpansionWithTheDeskShutGivesTheVarqLegsFtAtOnePoint(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMvDeskOpeningPricePoint(e, id, amount, 0, recipient, data);

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint rtIn;
    mathint swapFt;
    rtIn, swapFt = mvDeskPointSwap();
    satisfy(rtIn == MV_DESK_POINT_RT_SOLD_ALONE() && swapFt == MV_DESK_POINT_SWAP_FT_ALONE()
        && to_mathint(ftOut) == MV_DESK_POINT_FT_ALONE(),
        "the expansion alone gives its FT at the point");
}
