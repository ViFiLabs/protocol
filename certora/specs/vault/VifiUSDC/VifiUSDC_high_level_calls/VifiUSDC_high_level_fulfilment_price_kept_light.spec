// A fulfilment keeps the share price at its strike, its roundings proved apart. Own file: its own mulDiv model.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/pricing/VifiUSDC_fulfilment_rounding_fact_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// PROVER: any answer, the same for the same operands and rounding, so it covers the exact quotient and divides nothing
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    return ghostVuMulDivQuotient(numerator, multiplier, denominator, roundingUp);
}

// --- high_level ---

// VU-HL-81c: a fulfilled batch leaves the share price at its strike, up only by rounding.
// NOTE: The strike is the price after the call's own mark and time fees. The book it was struck on is the book after
// the call plus the batch's gross, since funding the epoch and booking the fees move no holders' book.
rule hlVuAFulfilmentKeepsThePriceAtItsStrikeByItsRoundings(env e) {
    setupVifiUSDCValidState(e);
    mathint ep = ghostVuSettlementEpoch64;

    fulfillEpoch(e);

    uint64 priced = assert_uint64(ep);
    mathint strike = ghostVuEpochPE256[priced];
    mathint batch = ghostVuEpochSharesRequested256[priced];
    mathint navAfter = liveNav(e);
    mathint supplyAfter = ghostERC20TotalSupply256[_VifiUSDC];

    mathint w = USDC_TO_WAD_VU_CVL();
    mathint open = MV_CVL_NAV_WAD() - (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * w
        + vuFfGross(batch, strike) * w;
    mathint book = open > 0 ? open : 0;
    require(vuFfTheBatchKeepsTheStrike(batch, book, supplyAfter + batch, navAfter, supplyAfter),
        "PROVED: hlVuABatchPaidAtItsStrikeKeepsTheSharePrice");

    assert(VU_FF_PRICE_KEPT_AT_THE_STRIKE(strike, batch, navAfter, supplyAfter),
        "the fulfilment keeps its strike, up only by rounding");
}
