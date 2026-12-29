// Entry file for the reservation invariants at redeem and withdraw, mulDiv bracketed by its two products. Own file: its own mulDiv summary.

import "VifiUSDC_LinkedMetaVifi_valid_state_reservation.spec";

// The vault's own valid state as its scene proved it, over the joint floor (the reservation spec's, restated here).
// UNSAFE: the vault's own valid state holds on the joint floor, unproven past the VifiUSDC scene
override function SETUP_FULL_VU(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCInvariants(e);
}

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

// Each invariant runs with its declaration's preserved blocks, the claim doors' blocks among them.
use invariant outstandingObligationIsWhatOpenEpochsOwe;
use invariant epochDeliversAtMostItsFunding;
use invariant coreReservationIsWhatOpenEpochsHoldFunded;
