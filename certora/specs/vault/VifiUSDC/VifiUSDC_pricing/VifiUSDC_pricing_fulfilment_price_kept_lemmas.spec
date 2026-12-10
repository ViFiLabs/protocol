// A batch paid at the floored strike keeps the share price and lifts it only by rounding. Own file: no contract call.

import "../setup/VifiUSDC_base.spec";

// The price half of a fulfilment on the fixed code, with no contract call: the strike floors the price on the holders'
// book, the gross floors the batch's worth at the strike, and the book loses the gross as the supply loses the batch.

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

// VU-UT-26a: a batch burned at the floored strike never lowers the share price, nor lifts it past rounding.
// NOTE: With W = USDC_TO_WAD and S = 10^DECIMALS_OFFSET, the price after, (book less gross * W, floored at zero, + W)
// over (supply - batch + S), is at least the strike and under it plus one wei and (batch + 2 * W * 1e18) / that supply.
rule utVuABatchPaidAtTheFlooredStrikeKeepsThePriceUpOnlyByRounding(uint256 book, uint256 supply, uint256 batch) {
    require(batch <= supply, "SAFE: fulfillEpoch's burn reverts past the supply");

    mathint w = USDC_TO_WAD_VU_CVL();
    mathint wad = WAD_VU_CVL();
    mathint s0 = supply + 10^DECIMALS_OFFSET_VU_CVL();
    mathint strike = mulDivRoundingCVL(book + w, wad, s0, false);
    mathint gross = mulDivRoundingCVL(batch, strike, SHARE_PRICE_TO_USDC_VU_CVL(), false);

    mathint bookAfter = book > gross * w ? book - gross * w : 0;
    mathint s1 = s0 - batch;
    mathint navSide = (bookAfter + w) * wad;

    assert(navSide >= strike * s1 && navSide < (strike + 1) * s1 + batch + 2 * w * wad,
        "the floored strike keeps the price, up only by rounding");
}
