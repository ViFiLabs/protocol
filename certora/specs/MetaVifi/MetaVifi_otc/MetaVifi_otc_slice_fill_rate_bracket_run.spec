// Entry file for a forward fill's FT per net dollar against the mint price, the band clip answered free and each
// mulDiv bracketed by its two products. Own file: that answer and that bracket.

import "MetaVifi_otc_slice_fill_ft_per_dollar.spec";

methods {
    // SAFE: the clip returns at most the fill it is asked to size, so any such fill covers its answer
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => otcFillRateClipFreeCVL(asked);
}

// A clip's answer: any fill up to the one it is asked to size, as in otc_slice_fills_free_clip.conf.
function otcFillRateClipFreeCVL(uint256 asked) returns uint256 {
    uint256 filled;
    require(filled <= asked, "SAFE: a clip fills at most what it is asked");
    return filled;
}

// NOTE: The rule as written; only the clip and the mulDiv change. It timed out at 75 min in its own conf.
// The free clip returns any fill up to the one asked, which covers every fill the code's clip returns,
// and the asserts are then checked for each such fill; so an assert Verified here holds for the code.
use rule hlMvAForwardFillGivesFtPerNetDollarWithinOneBandUnderTheMintPrice;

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
