// A mint's gross, less its fee, keeps the share price and lifts it only by rounding. Own file: no contract call.

import "../setup/VifiUSDC_base.spec";
import "../setup/unit/VifiUSDC_unit_tests_marked_price_mint_fee_up_definitions.spec";

// The price half of a mint on the fixed code, with no contract call: the gross a mint is charged at the marked price,
// less its entry fee rounded up, joins the holders' book as the shares join the supply.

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

// --- unit_tests ---

// VU-UT-24a: a mint's net joining the book never lowers the share price, nor lifts it past rounding.
// NOTE: With W = USDC_TO_WAD and S = 10^DECIMALS_OFFSET, at any book and supply, the price (book + W) / (supply + S)
// moves to (book + net * W + W) / (supply + shares + S), up by under (W + 1) / (supply + shares + S).
rule utVuAMintsGrossLessItsFeeKeepsThePriceUpOnlyByRounding(uint256 shares, uint256 book, uint256 supply,
    uint16 entry)
{
    require(to_mathint(entry) <= MAX_ENTRY_FEE_BPS_VU_CVL(), "SAFE: setFees refuses an entry fee above its cap");

    mathint gross = vuMpGrossForSharesFeeUp(shares, book, supply, entry);
    mathint net = gross - VU_ENTRY_FEE_ROUNDED_UP(gross, entry);

    mathint w = USDC_TO_WAD_VU_CVL();
    mathint s0 = supply + 10^DECIMALS_OFFSET_VU_CVL();
    mathint navSide = (book + net * w + w) * s0;
    mathint kept = (book + w) * (s0 + shares);

    assert(navSide >= kept && navSide < kept + (w + 1) * s0,
        "the mint's net keeps the price, up only by rounding");
}
