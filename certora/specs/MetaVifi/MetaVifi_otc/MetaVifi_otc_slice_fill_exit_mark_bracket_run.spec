// Entry file for a forward fill's FT per net dollar against the exit mark, the band clip answered free and each
// mulDiv bracketed by its two products. Own file: that answer and that bracket.

import "MetaVifi_otc_slice_fill_ft_per_dollar.spec";

methods {
    // SAFE: the clip returns at most the fill it is asked to size, so any such fill covers its answer
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => otcFillExitMarkClipFreeCVL(asked);
}

// A clip's answer: any fill up to the one it is asked to size, as in otc_slice_fill_rate_bracket.conf.
function otcFillExitMarkClipFreeCVL(uint256 asked) returns uint256 {
    uint256 filled;
    require(filled <= asked, "SAFE: a clip fills at most what it is asked");
    return filled;
}

// NOTE: The rule as written; only the clip and the mulDiv change. It timed out at 75 min in its own conf.
// The bracket binds the same integer as the floor, so a Verified here holds for the code.
use rule hlMvAForwardFillGivesNoMoreFtPerNetDollarThanTheExitMark;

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
