// Entry file for the pair invariants at the expansion, mulDiv bracketed by its two products. Own file: that bracket.

import "MetaVifi_currency_pair_valid_state_baseline_run.spec";

// The ledger group.
use invariant reservationWithinFloatAcrossCurrencies;
use invariant custodySlackNonNegativeAcrossCurrencies;
use invariant liveHeadroomNonNegativeForEachCurrency;
use invariant redemptionSupplyIsPositionPlusParkedForEachCurrency;
use invariant parkedFiatHeldForEachCurrency;
use invariant redemptionHeldOnlyByCoreAndPoolForEachCurrency;
use invariant poolRedemptionIsPositionForEachCurrency;

// The termination group.
use invariant terminatedHasLockedRateForEachCurrency;
use invariant lockedRateImpliesTerminatedForEachCurrency;
use invariant terminatedHasNoParkedRedemptionForEachCurrency;
use invariant terminatedHasNoHubForEachCurrency;
use invariant terminatedHasNoVaultFeesForEachCurrency;

// The run spec's mode override, repeated here: an override binds only in the verify spec. Every preserved block's
// start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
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
