// The rounding fact of an epoch's fulfilment, stated once: the soundness file proves it on the exact integers, and the
// rule on the vault's own call takes it for the figures that call priced at.

import "../core/VifiUSDC_two_run_claims_table_definitions.spec";

// The price an epoch is struck at, on a book of n (WAD) over s shares (VifiUSDC.fulfillEpoch).
function vuFfStrike(mathint n, mathint s) returns mathint {
    return mulDivRoundingCVL(n + USDC_TO_WAD_VU_CVL(), WAD_VU_CVL(), s + 10^DECIMALS_OFFSET_VU_CVL(), false);
}

// The USDC a batch of shares is worth at a strike, before the exit fee (VifiUSDC.fulfillEpoch).
function vuFfGross(mathint batch, mathint strike) returns mathint {
    return mulDivRoundingCVL(batch, strike, SHARE_PRICE_TO_USDC_VU_CVL(), false);
}

// The share price after a batch is burnt against its strike, by products: never lower, and higher by under one wei a
// share plus the batch and two raw USDC units in wei, spread over the supply after.
definition VU_FF_PRICE_KEPT_AT_THE_STRIKE(mathint strike, mathint batch, mathint navAfter, mathint supplyAfter)
    returns bool =
    (navAfter + USDC_TO_WAD_VU_CVL()) * WAD_VU_CVL() >= strike * (supplyAfter + 10^DECIMALS_OFFSET_VU_CVL())
    && (navAfter + USDC_TO_WAD_VU_CVL()) * WAD_VU_CVL()
        < (strike + 1) * (supplyAfter + 10^DECIMALS_OFFSET_VU_CVL())
            + batch + 2 * USDC_TO_WAD_VU_CVL() * WAD_VU_CVL();

// Where a batch's gross leaves the book, floored at zero, as its shares leave the supply, the strike is kept.
function vuFfTheBatchKeepsTheStrike(mathint batch, mathint book, mathint supply, mathint navAfter, mathint supplyAfter)
    returns bool
{
    mathint strike = vuFfStrike(book, supply);
    mathint left = book - vuFfGross(batch, strike) * USDC_TO_WAD_VU_CVL();
    return batch <= supply && supplyAfter == supply - batch && navAfter == (left > 0 ? left : 0)
        => VU_FF_PRICE_KEPT_AT_THE_STRIKE(strike, batch, navAfter, supplyAfter);
}
