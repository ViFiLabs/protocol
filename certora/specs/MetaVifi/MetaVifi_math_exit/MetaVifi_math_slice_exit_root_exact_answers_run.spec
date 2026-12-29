// Entry file for the exit root's rule, its divisions, roots, log and shifts bracketed. Own file: those answers.

import "MetaVifi_math_slice_exit_root.spec";
import "../setup/math/MetaVifi_math_slice_exit_root_facts_definitions.spec";

methods {
    // SAFE: the floor root, one up on Ceil or Expand when its square is short of a; the library never reverts
    function Math.sqrt(uint256 a, Math.Rounding rounding) internal returns (uint256)
        => sqrtRoundingExitRootCVL(a, rounding);

    // SAFE: the floor of the base-2 log, zero for zero, exactly; the library never reverts
    function Math.log2(uint256 x) internal returns (uint256) => log2ExitRootCVL(x);

    // SAFE: value over 2^shift rounded up, exactly; it reverts from shift 256 on, where the code's mask underflows
    function ExitMath._shiftUp(uint256 value, uint256 shift) internal returns (uint256)
        => shiftUpExitRootCVL(value, shift);
}

// NOTE: The rule as written. Every answer below is the code's own integer, and the two facts taken hold for every
// integer, so no run of the code is left out.
use rule hlMvAnExitsSizeIsAtMostTheExactSmallerRoot;

// The last three values given to _shiftUp, oldest first, their answers, and the unit 2^shift. In ExitMath they are the
// exit's fiat, the pooled fiat and the rate times the reserve.
persistent ghost mathint ghostExitFiat;
persistent ghost mathint ghostExitPooled;
persistent ghost mathint ghostExitBurned;
persistent ghost mathint ghostExitFiatUp;
persistent ghost mathint ghostExitPooledUp;
persistent ghost mathint ghostExitBurnedUp;
persistent ghost mathint ghostExitUnit;

// ExitMath._shiftUp: the one integer whose product with 2^shift reaches the value and whose predecessor's does not
function shiftUpExitRootCVL(uint256 value, uint256 shift) returns uint256 {
    // From shift 256 on, 1 << shift is 0 and the checked (1 << shift) - 1 reverts.
    if (shift >= 256) {
        revert("_shiftUp's mask underflows");
    }
    // Written as the code writes it in the denominator, so both read as one number.
    mathint unit = 1 << shift;
    uint256 up;
    require(up * unit >= to_mathint(value) && (up - 1) * unit < to_mathint(value),
        "SAFE: the one integer the two products bracket");
    ghostExitFiat = ghostExitPooled;
    ghostExitFiatUp = ghostExitPooledUp;
    ghostExitPooled = ghostExitBurned;
    ghostExitPooledUp = ghostExitBurnedUp;
    ghostExitBurned = to_mathint(value);
    ghostExitBurnedUp = to_mathint(up);
    ghostExitUnit = unit;
    return up;
}

// Math.sqrt(a, rounding): the floor root, or the rounded-up one on Ceil (1) and Expand (3), then fact 1
function sqrtRoundingExitRootCVL(uint256 a, Math.Rounding rounding) returns uint256 {
    bool roundingUp = to_mathint(rounding) == 1 || to_mathint(rounding) == 3;
    uint256 root;
    require(roundingUp
        ? (root * root >= to_mathint(a) && (root == 0 || (root - 1) * (root - 1) < to_mathint(a)))
        : (root * root <= to_mathint(a) && (root + 1) * (root + 1) > to_mathint(a)),
        "SAFE: the one integer the two squares bracket");
    require(EXIT_PARTS_ROUND_UP(ghostExitFiat, ghostExitPooled, ghostExitBurned, ghostExitFiatUp, ghostExitPooledUp,
            ghostExitBurnedUp, to_mathint(root), ghostExitUnit)
        => EXIT_DENOMINATOR_PAST_THE_EXACT(ghostExitFiat, ghostExitPooled, ghostExitBurned,
            (ghostExitFiatUp + ghostExitPooledUp + ghostExitBurnedUp + root) * ghostExitUnit),
        "PROVED: exitMathRoundedUpPartsGiveADenominatorPastTheExactOne");
    return root;
}

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products, then fact 2 for the quotient cut
// below the multiplier, as ExitMath cuts it below the reserve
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
    mathint size = to_mathint(result) < multiplier ? to_mathint(result) : multiplier - 1;
    require(EXIT_SIZE_OVER_THAT_DENOMINATOR(ghostExitFiat, ghostExitPooled, ghostExitBurned, denominator, multiplier,
            to_mathint(result), size)
        => EXIT_SIZE_UNDER_THE_ROOT(ghostExitFiat, ghostExitPooled, ghostExitBurned, multiplier, size),
        "PROVED: exitMathASizeOverThatDenominatorIsAtMostTheExactRoot");
    return result;
}

// PROVER: the floor square root sqrtCVL returns, bracketed by its two squares in place of the ghost's axioms
override function sqrtCVL(uint256 a) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    uint256 root;
    require(root * root <= to_mathint(a) && (root + 1) * (root + 1) > to_mathint(a),
        "SAFE: the one integer the two squares bracket");
    return root;
}

// Math.log2(x): zero for zero, else the one exponent r with 2^r <= x < 2^(r + 1)
function log2ExitRootCVL(uint256 x) returns uint256 {
    if (x == 0) {
        return 0;
    }
    uint256 r;
    require(r < 256, "SAFE: the log of a 256-bit number is below 256");
    mathint power = 1 << r;
    require(power <= to_mathint(x) && to_mathint(x) < 2 * power, "SAFE: the one integer the two powers bracket");
    return r;
}
