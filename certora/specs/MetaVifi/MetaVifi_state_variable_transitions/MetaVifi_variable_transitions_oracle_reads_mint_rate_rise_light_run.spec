// Entry file for a 1,000 USDC purchase that never asks the oracle, unreached code cut. Own file: those cuts.

import "MetaVifi_variable_transitions_oracle_reads_mint.spec";
import "../setup/currency/MetaVifi_round_trip_rate_rise_desk_off_cuts.spec";
import "../setup/currency/MetaVifi_round_trip_real_registration_definitions.spec";
import "../setup/core/MetaVifi_real_unread_limits_definitions.spec";

// ==================== Definitions ====================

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

// The scene's setup word for word, then the trip's start: a currency just after its registration, the rate up 5%, the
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
    require(e.block.number == 54042127, "SCOPE: the deployment chain's block at the purchase's second");
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, ghostMvCurrencyIdOne);
    require(w.blockLow == 0 && w.sBlock == 0 && w.mark == 0 && w.markTime == 0,
        "SCOPE: the desk's record still empty, as the registration leaves it");
}

// The payer model's record, for the one purchase of 1,000 USDC. The core calls its payer after the mint and after v4
// has paid for the sale, so the purchase's size and v4's answer are both pinned here.
override function payVARQCallbackCVL(address payer, address core, bytes32 id, address token, uint256 owed) {
    require(id == ghostMvCurrencyIdOne && token == _MetaVifi.usdc() && to_mathint(owed) == MV_TRIP_USDC_IN(),
        "SCOPE: the one purchase asked for the caller's whole 1,000 USDC");
    mvTripPoolAnswersTheSale();
    ghostVARQCallbackCalls = ghostVARQCallbackCalls + 1;
    ghostVARQCallbackLastPayer = payer;
    ghostVARQCallbackLastId = id;
    ghostVARQCallbackLastToken = token;
    ghostVARQCallbackLastOwed256 = owed;
    ghostVARQCallbackLastPaid256 = owed;
    // SCOPE: the caller pays the 1,000 USDC it owes and gives nothing else
    require(transferERC20CVL(token, payer, core, owed), "ASSERT: the payer's transfer succeeds");
}

// ==================== Properties ====================

// NOTE: The rule as written, over the setup above; the rule's own run file takes any start.
// NOTE: The recipient and the callback data stay the rule's free inputs. Every expansion that returns has asked its
// payer once, so the pins in the payer's answer hold for each of them.
use rule hlMvADeskOffExpansionNeverAsksTheOracle;
