// Entry file for the invariants at the expansion, mulDiv bracketed by its two products. Own file: that bracket.

import "MetaVifi_valid_state_baseline_run.spec";

// The ledger group.
use invariant parkedFiatHeld;
use invariant reservationWithinFloat;
use invariant custodySlackNonNegative;
use invariant liveHeadroomNonNegative;
use invariant redemptionSupplyIsPositionPlusParked;
use invariant redemptionHeldOnlyByCoreAndPool;
use invariant poolRedemptionIsPosition;

// The retired group.
use invariant deprecatedAdapterUnset;
use invariant unregisteredCurrencyNotPaused;
use invariant unregisteredCurrencyNotCosigned;
use invariant unregisteredCurrencyHasNoDefendSpend;
use invariant unregisteredCurrencyHasNoDefendWindow;
use invariant unregisteredCurrencyHasNoOtcLimit;
use invariant unregisteredCurrencyHasNoRetentionFloor;
use invariant unregisteredCurrencyHasNoRedemptionFloor;
use invariant unregisteredCurrencyHasNoRentIndex;
use invariant unregisteredCurrencyHasNoBreachRecord;

// The termination group.
use invariant terminatedHasLockedRate;
use invariant lockedRateImpliesTerminated;
use invariant terminatedHasNoParkedRedemption;
use invariant terminatedHasNoHub;
use invariant terminatedHasNoVaultFees;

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
