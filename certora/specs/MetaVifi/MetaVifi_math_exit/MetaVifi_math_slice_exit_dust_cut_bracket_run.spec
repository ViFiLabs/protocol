// Entry file for the cut exit's shortfall, its divisions bracketed by products. Own file: those brackets.

import "MetaVifi_math_slice_exit_dust_cut.spec";

// NOTE: The parent as written, its square root, mulDiv and the pool leg's divisor bracketed by products.
use rule hlMvAnAcceptedCutExitFallsShortOfItsBestSizeByAtMostTheRootsRoundingAndOneDollar;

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

// PROVER: the floor square root sqrtCVL returns, bracketed by its two squares in place of the ghost's axioms
override function sqrtCVL(uint256 a) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    uint256 root;
    require(root * root <= a && (root + 1) * (root + 1) > a,
        "SAFE: binds the root, the one integer the two squares bracket");
    return root;
}

// PROVER: the pool leg's ceil(yF * x / (xR - x)) bracketed by two products instead of /; every caller keeps x below
// xR first, so 0 stands where the parent would divide by nothing
override function mvSlicePoolLegCVL(mathint x, mathint xR, mathint yF) returns mathint {
    mathint d = xR - x;
    if (d <= 0) {
        return 0;
    }
    mathint leg;
    require(leg * d >= yF * x && (leg - 1) * d < yF * x,
        "SAFE: binds the quotient, the one integer the two products bracket");
    return leg;
}
