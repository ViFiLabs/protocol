// Entry file for a purchase that never asks the oracle, from one start after a rate rise. Own file: that start.

import "MetaVifi_variable_transitions_oracle_reads_mint.spec";
import "../setup/currency/MetaVifi_round_trip_real_registration_definitions.spec";
import "../setup/core/MetaVifi_real_unread_limits_definitions.spec";

// The rule's own file, word for word: the staleness formula, which also counts the read.
override function ogIsStaleCVL(address gate, bytes32 currencyId, env e) returns bool {
    ghostMvStaleReads = ghostMvStaleReads + 1;
    return e.block.timestamp - ghostOgCvlAcceptedAt64[gate][currencyId] > ghostOgCvlTauStale64[gate][currencyId];
}

// PROVER: the same integer as the shared mulDivRoundingCVL, bracketed by products instead of / and %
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

// The scene's setup word for word, then MV-RC-301's start: a currency just after its registration, the rate up 5%, the
// desk off, no venue listed, and a caller with 1,000 USDC.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    bytes noData;
    setupMvRoundTripAfterARateRise(e, ghostMvCurrencyIdOne, noData);
    mvTripPinTheRestOfTheRegistration(e);
    mvRealFiatHolders();
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
    require(ghostMvAycVenuesElements[0] == 0 && ghostMvAycVenuesElements[1] == 0 && !ghostMvAycExemptionSpent,
        "SCOPE: an empty venue list, and the first listing's exemption still unspent");
}

// NOTE: The rule as written, over the setup above; the rule's own run file takes any start.
// NOTE: The amount, the recipient and the callback data stay the rule's free inputs, and v4's answer is the model's.
use rule hlMvADeskOffExpansionNeverAsksTheOracle;
