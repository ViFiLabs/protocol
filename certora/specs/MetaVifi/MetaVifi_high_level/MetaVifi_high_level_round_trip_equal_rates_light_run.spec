// Entry file for the round trip at equal rates, with the code it never uses answered. Own file: those answers.

import "MetaVifi_high_level_round_trip_equal_rates.spec";
import "../setup/varq_curve/MetaVifi_varq_round_trip_light_definitions.spec";

// The pool answers each swap freely, but for one fact of its curve.
override function swapPoolManagerCVL(address pm, address caller, PoolIdLibrary.PoolKey key, Hooks.SwapParams params)
    returns BalanceDeltaLibrary.BalanceDelta {
    return mvTripSwapCVL(pm, caller, key, params);
}

// PROVER: the same integer as the shared mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    return mvTripMulDivCVL(numerator, multiplier, denominator, roundingUp);
}

// NOTE: The rule as written; its setup turns the desk off and both its trades name an exact input.
use rule hlMvBuyingFiatAndSellingItBackAtEqualRatesGainsNothing;

// NOTE: The reach as written, on the same answers.
use rule rcMvACallerBuysFiatAndSellsItBackAtEqualRates;
