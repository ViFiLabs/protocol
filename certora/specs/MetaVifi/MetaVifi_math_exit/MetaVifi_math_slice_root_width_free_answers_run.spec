// Entry file for the exit root's width rule, roots and mulDiv quotients answered freely. Own file: those answers.

import "MetaVifi_math_slice_root_width.spec";

methods {
    // SAFE: any root up to 2^128, as every floor or rounded-up root of a 256-bit number is; the library never reverts
    function Math.sqrt(uint256 a, Math.Rounding rounding) internal returns (uint256)
        => sqrtRoundingFreeCVL(a, rounding);

    // SAFE: the floor of the base-2 log, zero for zero, exactly; the library never reverts
    function Math.log2(uint256 x) internal returns (uint256) => log2BracketCVL(x);

    // SAFE: value over 2^shift rounded up, exactly; it reverts from shift 256 on, where the code's mask underflows
    function ExitMath._shiftUp(uint256 value, uint256 shift) internal returns (uint256)
        => shiftUpBracketCVL(value, shift);
}

// NOTE: The rule as written; the free answers cover every value the code returns, so a pass holds for the exact ones,
// while a counterexample's answers are checked against the exact integers before it is read.
use rule utMvTheExitRootSizesEveryExitOfTheAdmittedWidths;

// PROVER: mulDiv's refusals as the library has them, a zero denominator and a quotient past 256 bits, then any quotient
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

// PROVER: any floor root below 2^128, which the floor root of every 256-bit number is
override function sqrtCVL(uint256 a) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    uint256 root;
    require(root < 2^128, "SAFE: the floor root of a 256-bit number is below 2^128");
    return root;
}

// Math.sqrt(a, rounding) answered freely: the free floor root, one up on Ceil (1) or Expand (3) or not
function sqrtRoundingFreeCVL(uint256 a, Math.Rounding rounding) returns uint256 {
    uint256 root = sqrtCVL(a);
    bool up;
    // The sum fits 256 bits: the root is below 2^128.
    return require_uint256(root + (up ? 1 : 0));
}

// Math.log2(x): zero for zero, else the one exponent r with 2^r <= x < 2^(r + 1)
function log2BracketCVL(uint256 x) returns uint256 {
    if (x == 0) {
        return 0;
    }
    uint256 r;
    require(r < 256, "SAFE: the log of a 256-bit number is below 256");
    mathint p = 2^r;
    require(p <= to_mathint(x) && to_mathint(x) < 2 * p, "SAFE: the one integer the two powers bracket");
    return r;
}

// ExitMath._shiftUp: value >> shift is value over 2^shift and the masked bits its remainder, so it returns that
// quotient rounded up
function shiftUpBracketCVL(uint256 value, uint256 shift) returns uint256 {
    // From shift 256 on, 1 << shift is 0 and the checked (1 << shift) - 1 reverts.
    if (shift >= 256) {
        revert("_shiftUp's mask underflows");
    }
    mathint p = 2^shift;
    uint256 up;
    require(up * p >= to_mathint(value) && (up - 1) * p < to_mathint(value),
        "SAFE: the one integer the two products bracket");
    return up;
}
