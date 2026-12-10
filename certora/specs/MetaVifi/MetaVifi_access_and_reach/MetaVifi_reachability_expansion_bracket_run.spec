// The expansion's reach under the oracle's rate as written, mulDiv and root bracketed. Own file: those brackets.

import "MetaVifi_reachability.spec";

// NOTE: The rule as written; it timed out in reachability.conf. The brackets answer the same
// integers, so a witness here is one of the rule as written.
use rule rcMvExpansionBelowOracleRateRaisingHeadroomIsReachable;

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
