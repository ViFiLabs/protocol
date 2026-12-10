// Entry file for the root width rules, each division, root, log and shift bracketed. Own file: those brackets.

import "MetaVifi_math_slice_root_width.spec";

methods {
    // SAFE: the floor root, one up on Ceil or Expand when its square is short of a; the library never reverts
    function Math.sqrt(uint256 a, Math.Rounding rounding) internal returns (uint256)
        => sqrtRoundingBracketCVL(a, rounding);

    // SAFE: the floor of the base-2 log, zero for zero, exactly; the library never reverts
    function Math.log2(uint256 x) internal returns (uint256) => log2BracketCVL(x);

    // SAFE: value over 2^shift rounded up, exactly; it reverts from shift 256 on, where the code's mask underflows
    function ExitMath._shiftUp(uint256 value, uint256 shift) internal returns (uint256)
        => shiftUpBracketCVL(value, shift);
}

// NOTE: The two rules as written, every mulDiv, square root, base-2 log and _shiftUp answered by its exact integer,
// bracketed by products or powers in place of / and %, the ghost's axioms and the bit steps.
use rule utMvTheExitRootSizesEveryExitOfTheAdmittedWidths;
use rule utMvTheExactOutNetIsComputedForEveryTargetOfTheAdmittedWidths;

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
        "SAFE: the one integer the two products bracket");
    return result;
}

// PROVER: the floor square root sqrtCVL returns, bracketed by its two squares in place of the ghost's axioms
override function sqrtCVL(uint256 a) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    uint256 root;
    require(root * root <= a && (root + 1) * (root + 1) > a, "SAFE: the one integer the two squares bracket");
    return root;
}

// Math.sqrt(a, rounding) as the library builds it on the floor root: one up on Ceil (1) or Expand (3) when the
// root's square falls short of a
function sqrtRoundingBracketCVL(uint256 a, Math.Rounding rounding) returns uint256 {
    uint256 root = sqrtCVL(a);
    bool up = to_mathint(rounding) == 1 || to_mathint(rounding) == 3;
    // The sum fits 256 bits: the floor root of a 256-bit number is below 2^128.
    return require_uint256(root + ((up && root * root < to_mathint(a)) ? 1 : 0));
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

// ExitMath._shiftUp: value >> shift is value over 2^shift and the masked bits its remainder, so _shiftUp's return
// line gives that quotient rounded up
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
