// Entry file for the epoch close restatements, mulDiv bracketed by its two products. Own file: its own mulDiv summary.

import "VifiUSDC_high_level_issue_restatements.spec";

// Runs the two claims on an epoch's rounding with mulDiv bracketed by its two products, so no mulDiv on their
// paths divides. It states each as written; the two overrides below are the rules' spec's, restated here.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// NOTE: The invariant as written, with its preserved block, its mulDiv bracketed by products.
use invariant claimedSharesAtTheRateExceedTheDeliveredByLessThanOneUnitPerPayout;

// NOTE: The rule as written, its mulDiv bracketed by products.
use rule hlVuAClosedEpochLeavesLessThanOneUnitPerPayoutUndelivered;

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
