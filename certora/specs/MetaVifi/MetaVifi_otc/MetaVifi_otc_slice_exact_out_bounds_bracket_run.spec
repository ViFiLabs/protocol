// Entry file for the exact-out bounds and the forward fee split, the band clips answered free and each mulDiv
// bracketed by its two products. Own file: that answer and that bracket.

import "MetaVifi_otc_slice_exact_out_bounds.spec";

methods {
    // SAFE: both clips return at most the fill they are asked to size, so any such fill covers their answer
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => otcExactOutBracketClipFreeCVL(asked);
    function OtcLib._clipReverse(OtcLib.Standing memory, uint256, uint256 asked) internal
        returns (uint256) => otcExactOutBracketClipFreeCVL(asked);
}

// A clip's answer: any fill up to the one it is asked to size, as in otc_slice_exact_out_bounds_free_clip.conf.
function otcExactOutBracketClipFreeCVL(uint256 asked) returns uint256 {
    uint256 filled;
    require(filled <= asked, "SAFE: a clip fills at most what it is asked");
    return filled;
}

// NOTE: The rule as written; only the clips and the mulDiv change. With the clips free it timed out at 75 min.
// The bracket binds the same integer as the floor, so a Verified here holds for the code.
use rule hlMvAnExactOutReverseFillTakesNoMoreFiatThanItsHubCanPayFor;

// NOTE: The rule as written; only the clips and the mulDiv change, as for the intake rule above.
use rule hlMvAnExactOutReverseFillPaysAtMostWhatItsFiatBuys;

// NOTE: The rule as written; only the clips and the mulDiv change. Two more confs also run it, one forward entry each.
use rule hlMvAForwardFillSplitsItsFeeBetweenTheVaultAndTheGuarantors;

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
