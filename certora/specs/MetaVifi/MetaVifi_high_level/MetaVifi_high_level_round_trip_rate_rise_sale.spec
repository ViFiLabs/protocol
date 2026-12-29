// The sale of fiat tokens just bought after a rate rise. Own file: the round trip's second trade, expected to fail.

import "../setup/currency/MetaVifi_round_trip_rate_rise_steps_definitions.spec";
import "../setup/currency/MetaVifi_round_trip_real_registration_definitions.spec";
import "../setup/core/MetaVifi_real_whole_start_definitions.spec";
// PROVER: the cuts of the trades after a rate fall hold here too: 111,000 USDC idle, 1,039 paid out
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

// MV-HL-68f: after a 5% rate rise, selling back just-bought fiat tokens returns no profit.
// UNSAFE: one currency just after its registration, one caller and one trade of 1,000 USDC; we lose other starts
rule hlMvSellingBackFiatBoughtAfterARateRiseReturnsNoProfit(env e, bytes32 id, bytes data) {
    setupMvSaleAfterARateRise(e, id, data);
    mvTripPinTheRestOfTheRegistration(e);
    mvRealWholeStart(false);
    require(ghostOptimalR(1454640015174399042894059, 50950476190476190475573, 3260519084825600957128089,
        1331541217522150360785) == 1041356503606462439128,
        "PROVED: exitMathOptimalRAfterAPurchaseOf1000UsdcIsTheCodesSize");

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _MetaVifi.contraction(e, id, -1454640015174399042894059, e.msg.sender, data);
    mvTripPoolAnswersTheBuyback();

    assert(usdcOut <= MV_TRIP_USDC_IN(), "the caller gets back at most the USDC the purchase took");
}

// --- reachability ---

// MV-RC-300: after a 5% rate rise, a caller can sell back fiat tokens just bought.
rule rcMvACallerSellsBackFiatBoughtAfterARateRise(env e, bytes32 id, bytes data) {
    setupMvSaleAfterARateRise(e, id, data);
    mvTripPinTheRestOfTheRegistration(e);
    mvRealWholeStart(false);
    require(ghostOptimalR(1454640015174399042894059, 50950476190476190475573, 3260519084825600957128089,
        1331541217522150360785) == 1041356503606462439128,
        "PROVED: exitMathOptimalRAfterAPurchaseOf1000UsdcIsTheCodesSize");

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _MetaVifi.contraction(e, id, -1454640015174399042894059, e.msg.sender, data);
    mvTripPoolAnswersTheBuyback();

    satisfy(usdcOut == MV_TRIP_USDC_OUT(), "the sale returns, with the USDC the code computes");
}
