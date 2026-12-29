// The sale of fiat tokens just bought after a rate fall. Own file: the round trip's second trade, expected to fail.

import "../setup/currency/MetaVifi_round_trip_rate_fall_steps_definitions.spec";
import "../setup/currency/MetaVifi_round_trip_real_registration_definitions.spec";
import "../setup/core/MetaVifi_real_whole_start_definitions.spec";
import "../setup/currency/MetaVifi_round_trip_rate_fall_cuts.spec";

// PROVER: both rules make the sale alone, so the purchase leaves the scene with the calls the shared file cuts
methods {
    function _MetaVifi.expansion(bytes32, int256, address, bytes) external returns (uint256, uint256) => NONDET DELETE;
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

// MV-HL-68d: after a 10% rate fall, selling back just-bought fiat tokens returns no profit.
// UNSAFE: one currency just after its registration, one caller and one trade of 50,500 USDC; we lose other starts
rule hlMvSellingBackFiatBoughtAfterARateFallReturnsNoProfit(env e, bytes32 id, bytes data) {
    setupMvSaleAfterARateFall(e, id, data);
    mvTripPinTheRestOfTheRegistration(e);
    mvRealWholeStart(false);
    require(ghostOptimalR(62036854731582932305283387, 105954555555555555550332, 1567889168417067694738760,
        1196100000000000000062) == 50664761046271094954509,
        "PROVED: exitMathOptimalRAfterAPurchaseOf50500UsdcIsTheCodesSize");

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _MetaVifi.contraction(e, id, -62036854731582932305283387, e.msg.sender, data);
    mvTripFallPoolAnswersTheBuyback();

    assert(usdcOut <= MV_TRIP_FALL_USDC_IN(), "the caller gets back at most the USDC the purchase took");
}

// --- reachability ---

// MV-RC-296: after a 10% rate fall, a caller can sell back fiat tokens just bought.
rule rcMvACallerSellsBackFiatBoughtAfterARateFall(env e, bytes32 id, bytes data) {
    setupMvSaleAfterARateFall(e, id, data);
    mvTripPinTheRestOfTheRegistration(e);
    mvRealWholeStart(false);
    require(ghostOptimalR(62036854731582932305283387, 105954555555555555550332, 1567889168417067694738760,
        1196100000000000000062) == 50664761046271094954509,
        "PROVED: exitMathOptimalRAfterAPurchaseOf50500UsdcIsTheCodesSize");

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _MetaVifi.contraction(e, id, -62036854731582932305283387, e.msg.sender, data);
    mvTripFallPoolAnswersTheBuyback();

    satisfy(usdcOut == MV_TRIP_FALL_USDC_OUT(), "the sale returns, with the USDC the code computes");
}
