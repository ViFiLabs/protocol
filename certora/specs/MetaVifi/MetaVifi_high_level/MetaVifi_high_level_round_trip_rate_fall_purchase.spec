// What a purchase of fiat tokens right after a rate fall leaves. Own file: the first of the round trip's two trades.

import "../setup/currency/MetaVifi_round_trip_rate_fall_steps_definitions.spec";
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

// MV-HL-68c: a 50,500 USDC purchase after a 10% rate fall leaves exactly the computed books.
// UNSAFE: one currency just after its registration, one caller and one trade of 50,500 USDC; we lose other starts
rule hlMvBuyingFiatAfterARateFallLeavesExactlyTheComputedBooks(env e, bytes32 id, bytes data) {
    setupMvRoundTripAfterARateFall(e, id, data);

    uint256 usdcIn;
    uint256 fiatBought;
    usdcIn, fiatBought = _MetaVifi.expansion(e, id, -50500000000, e.msg.sender, data);
    mvTripFallPoolAnswersTheSale();

    assert(usdcIn == MV_TRIP_FALL_USDC_IN() && fiatBought == MV_TRIP_FALL_FIAT_BOUGHT(),
        "the purchase takes the USDC asked and gives the computed fiat tokens");
    assert(mvTripFallParametersHold(e, id), "the purchase keeps the currency's parameters and its rate");
    assert(mvTripFallBooksAfterThePurchase(), "the core's books and clocks are the computed ones");
    assert(mvTripFallTokensAfterThePurchase(e.msg.sender), "the token supplies and balances are the computed ones");
    assert(mvTripFallPoolsAfterThePurchase(), "the two pools stand where the sale starts");
}

// --- reachability ---

// MV-RC-295: after a 10% rate fall, a caller can buy fiat tokens with 50,500 USDC.
rule rcMvACallerBuysFiatAfterARateFall(env e, bytes32 id, bytes data) {
    setupMvRoundTripAfterARateFall(e, id, data);

    uint256 usdcIn;
    uint256 fiatBought;
    usdcIn, fiatBought = _MetaVifi.expansion(e, id, -50500000000, e.msg.sender, data);
    mvTripFallPoolAnswersTheSale();

    satisfy(usdcIn == MV_TRIP_FALL_USDC_IN() && fiatBought == MV_TRIP_FALL_FIAT_BOUGHT(),
        "the purchase returns, with the figures the code computes");
}
