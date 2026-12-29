// Entry file for the exit root's width rule with the terms shifted, answers free. Own file: that half of the shift.

import "MetaVifi_math_slice_root_width_free_answers_run.spec";

// ExitMath._shiftUp as the free-answers runner has it, on the paths whose common shift is one or more: the largest
// term reaches 2^SQUARE_HEADROOM_BITS, and the shift is Math.log2 of it over that power, plus one.
override function shiftUpBracketCVL(uint256 value, uint256 shift) returns uint256 {
    require(shift > 0, "SCOPE: the half where the largest term needs a shift; its twin runs the shift of zero");
    if (shift >= 256) {
        revert("_shiftUp's mask underflows");
    }
    mathint p = 2^shift;
    uint256 up;
    require(up * p >= to_mathint(value) && (up - 1) * p < to_mathint(value),
        "SAFE: the one integer the two products bracket");
    return up;
}

// NOTE: The rule as written, over the paths whose shift is one or more; with its twin's paths it covers every input.
use rule hlMvTheExitRootSizesEveryExitOfTheAdmittedWidths;

// PROVER: mulDiv's refusals as the library has them, a zero denominator and a quotient past 256 bits, then any
// quotient; the free-answers runner's, repeated in the spec the conf runs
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
    return result;
}

// PROVER: any floor root below 2^128, which the floor root of every 256-bit number is; repeated as above
override function sqrtCVL(uint256 a) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    uint256 root;
    require(root < 2^128, "SAFE: the floor root of a 256-bit number is below 2^128");
    return root;
}
