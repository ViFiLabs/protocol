// What a purchase of fiat tokens right after a rate rise leaves. Own file: the first of the round trip's two trades.

import "../setup/currency/MetaVifi_round_trip_rate_rise_steps_definitions.spec";
import "../setup/currency/MetaVifi_round_trip_real_registration_definitions.spec";
import "../setup/core/MetaVifi_real_unread_limits_definitions.spec";
// PROVER: the cuts of the trades after a rate fall hold here too: the same call, nothing paid from a venue
import "../setup/currency/MetaVifi_round_trip_rate_fall_cuts.spec";

// PROVER: both rules make the purchase alone, so the sale leaves the scene with the calls the shared file cuts
methods {
    function _MetaVifi.contraction(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;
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

// --- high_level ---

// MV-HL-68e: a 1,000 USDC purchase after a 5% rate rise leaves exactly the computed books.
// UNSAFE: one currency just after its registration, one caller and one trade of 1,000 USDC; we lose other starts
rule hlMvBuyingFiatAfterARateRiseLeavesExactlyTheComputedBooks(env e, bytes32 id, bytes data) {
    setupMvRoundTripAfterARateRise(e, id, data);

    uint256 usdcIn;
    uint256 fiatBought;
    usdcIn, fiatBought = _MetaVifi.expansion(e, id, -1000000000, e.msg.sender, data);
    mvTripPoolAnswersTheSale();

    assert(usdcIn == MV_TRIP_USDC_IN() && fiatBought == MV_TRIP_FIAT_BOUGHT(),
        "the purchase takes the USDC asked and gives the computed fiat tokens");
    assert(mvTripParametersHold(e, id), "the purchase keeps the currency's parameters and its rate");
    assert(mvTripBooksAfterThePurchase(), "the core's books and clocks are the computed ones");
    assert(mvTripTokensAfterThePurchase(e.msg.sender), "the token supplies and balances are the computed ones");
    assert(mvTripPoolsAfterThePurchase(), "the two pools stand where the sale starts");
}

// --- reachability ---

// MV-RC-301: after a 5% rate rise, a caller can buy fiat tokens with 1,000 USDC.
rule rcMvACallerBuysFiatAfterARateRise(env e, bytes32 id, bytes data) {
    setupMvRoundTripAfterARateRise(e, id, data);
    // Among these, genesis D at 27,909,000, which TerminationLib.recordGenesisD writes once, at the Issuer's seed. Each
    // leg is 13,954,500: a tenth of the 100,000 USDC provision at the genesis rate plus the premium, 1,329 + 66.45.
    mvTripPinTheRestOfTheRegistration(e);
    mvRealFiatHolders();
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
    require(ghostMvAycVenuesElements[0] == 0 && ghostMvAycVenuesElements[1] == 0 && !ghostMvAycExemptionSpent,
        "SCOPE: an empty venue list, and the first listing's exemption still unspent");

    uint256 usdcIn;
    uint256 fiatBought;
    usdcIn, fiatBought = _MetaVifi.expansion(e, id, -1000000000, e.msg.sender, data);
    mvTripPoolAnswersTheSale();

    satisfy(usdcIn == MV_TRIP_USDC_IN() && fiatBought == MV_TRIP_FIAT_BOUGHT(),
        "the purchase returns, with the figures the code computes");
}
