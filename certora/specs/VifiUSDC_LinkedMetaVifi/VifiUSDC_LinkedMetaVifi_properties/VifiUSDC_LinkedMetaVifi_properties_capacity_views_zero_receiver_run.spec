// Entry file for a deposit to the zero address, each stable pool answering from its books. Own file: its pool answers.

import "VifiUSDC_LinkedMetaVifi_properties_capacity_views.spec";
import "../../hooks/ssAMMHook/setup/ssAMMHook_cvl.spec";

// NOTE: The rule as written; only the stable pool's reads change. The core asks each live currency's pool for its
// reserves, scales and amplification to tell whether a termination is pending; each is any value the pool can store.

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

// SAFE: the rule and its door read the venues' value in one state
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostUmCapacityVenueValue128;
}

// SAFE: the rule and its door read each currency's vpAMM position, parked books and exit value in one state
override function libNavRowKeyedCVL(bytes32 id, bool atExitValue) returns mathint {
    if (atExitValue) {
        mathint assets = (ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id])
            * USDC_TO_WAD_MV_CVL();
        return assets > to_mathint(ghostUmCapacityNavExitOwed256[id]) ? assets - ghostUmCapacityNavExitOwed256[id] : 0;
    }
    return (ghostMvCurrencyQU256[id] + ghostMvCurrencyHU256[id] + libHeadroomKeyedCVL(id)) * USDC_TO_WAD_MV_CVL()
        + ghostUmCapacityNavPosition128[id] + ghostUmCapacityNavParked128[id];
}

// NOTE: The rule as written, over the pool answers above.
use rule rvUmDepositRefusesTheZeroReceiver;
