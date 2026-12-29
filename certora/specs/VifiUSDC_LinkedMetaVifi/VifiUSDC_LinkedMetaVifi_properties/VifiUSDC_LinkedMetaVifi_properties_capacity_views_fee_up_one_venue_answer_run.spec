// Entry file for a deposit and a mint under an open limit; venues and pools answer alike. Own file: its answers.

import "VifiUSDC_LinkedMetaVifi_properties_capacity_views_fee_up.spec";
import "../../MetaVifi/setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";
import "../../hooks/ssAMMHook/setup/ssAMMHook_cvl.spec";

// NOTE: The rules as written; only the venues' and the stable pools' reads change. The limit view and the door ask for
// the venues' status, and for each live currency's pool reserves, scales and amplification, in one block with no write
// to a venue or a pool between them, so on the chain both reads get the same answers.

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

// NOTE: The rule as written, checked at loop bound 1.
use rule rvUmAFundedDepositInsideTheOpenLimitGoesThroughWithTheFeeRoundedUp;

// NOTE: The rule as written, checked at loop bound 1.
use rule rvUmAFundedMintInsideTheOpenLimitGoesThroughWithTheFeeRoundedUp;
