// Entry file for the genesis invariants at the expansion, mulDiv bracketed by its two products. Own file: that bracket.

import "MetaVifi_currency_genesis_valid_state_run.spec";

// The registry group.
use invariant unregisteredCurrencyHasNoOtcLimitForAnyId;
use invariant listedCurrencyRegisteredForAnyId;
use invariant registeredCurrencyListedForAnyId;
use invariant registeredCurrencyHasThetaFloorForAnyId;
use invariant unregisteredCurrencyNotPausedForAnyId;
use invariant unregisteredCurrencyNotCosignedForAnyId;
use invariant unregisteredCurrencyHasNoDefendSpendForAnyId;
use invariant unregisteredCurrencyHasNoDefendWindowForAnyId;
use invariant unregisteredCurrencyHasNoRetentionFloorForAnyId;
use invariant unregisteredCurrencyHasNoRedemptionFloorForAnyId;
use invariant unregisteredCurrencyHasNoRentIndexForAnyId;
use invariant unregisteredCurrencyHasNoBreachRecordForAnyId;
use invariant currencyIdsUniqueForAnyId;
use invariant thetaFloorIsPositiveForAnyId;
use invariant thetaFloorOnlyOnRegisteredForAnyId;
use invariant registeredThetaFloorAtLeastTheCoreBoundForAnyId;

// The run spec's mode override, repeated here: an override binds only in the verify spec. Every preserved block's
// start state is the grounded one: the lane's mode setup without the currency zeroing.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyGenesisModeUnzeroed();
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
