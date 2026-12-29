// With shares live, a deposit or a mint is refused once the time fee takes all equity. Own file: its own mulDiv model.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_price_gate_definitions.spec";
import "../setup/core/VifiUSDC_two_run_claims_table_definitions.spec";
import "../setup/pricing/VifiUSDC_pricing_parity_accrual_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws; after the redraw, the call's first mark
// records the NAV it leaves.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
    if (ghostVifiKeeperMarkCalls == 1) {
        ghostVuNavAtFirstMark = MV_CVL_NAV_WAD();
    }
}

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products, one value per operands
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
    uint256 result = ghostVuMulDivQuotient(numerator, multiplier, denominator, roundingUp);
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}

// VU-RV-103: with shares live, a deposit is refused if the time fee takes all equity.
// NOTE: The fee is worked out before the call for any NAV, and the claim reads it at the NAV the call's mark leaves.
rule rvVuDepositRefusesWhenTheTimeFeeTakesAllTheEquity(env e, uint256 assets, address receiver, mathint markedNav) {
    setupVifiUSDCValidState(e);

    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint equity = markedNav > senior ? markedNav - senior : 0;
    mathint equityAfterTheFee = vuPpNavAfterAccrual(e, equity, supply);

    deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(supply != 0 && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark == markedNav
        && equityAfterTheFee == 0 => reverted, "no deposit is priced once its time fee leaves the holders no equity");
}

// VU-RV-104: with shares live, a mint is refused if the time fee takes all equity.
// NOTE: The fee is worked out before the call for any NAV, and the claim reads it at the NAV the call's mark leaves.
rule rvVuMintRefusesWhenTheTimeFeeTakesAllTheEquity(env e, uint256 shares, address receiver, mathint markedNav) {
    setupVifiUSDCValidState(e);

    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint equity = markedNav > senior ? markedNav - senior : 0;
    mathint equityAfterTheFee = vuPpNavAfterAccrual(e, equity, supply);

    mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(supply != 0 && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark == markedNav
        && equityAfterTheFee == 0 => reverted, "no mint is priced once its time fee leaves the holders no equity");
}
