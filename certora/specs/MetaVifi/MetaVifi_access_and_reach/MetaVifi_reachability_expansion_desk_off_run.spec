// The expansion's reach under the oracle's rate with the OTC desk off, once per sign. Own file: those two premises.

import "MetaVifi_reachability.spec";

// --- reachability ---

// MV-RC-05c: with the OTC desk off, an exact-in mint while the books' rate is under the oracle's can raise headroom.
rule rcMvAnExactInExpansionBelowOracleRateWithTheDeskOffCanRaiseHeadroom(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMetaVifiValidState(e);
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk off, so the mint takes the whole input");
    require(amount < 0, "SCOPE: the exact-in door");

    mathint oracleRate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    bool belowOracleRate = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        < oracleRate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint headroomBefore = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint headroomAfter = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    satisfy(belowOracleRate && headroomAfter > headroomBefore, "an exact-in mint below oR can grow the headroom");
}

// MV-RC-05d: with the OTC desk off, an exact-out mint while the books' rate is under the oracle's can raise headroom.
rule rcMvAnExactOutExpansionBelowOracleRateWithTheDeskOffCanRaiseHeadroom(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMetaVifiValidState(e);
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk off, so the mint takes the whole input");
    require(amount > 0, "SCOPE: the exact-out door");

    mathint oracleRate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    bool belowOracleRate = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        < oracleRate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint headroomBefore = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint headroomAfter = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    satisfy(belowOracleRate && headroomAfter > headroomBefore, "an exact-out mint below oR can grow the headroom");
}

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
        "SAFE: the one integer the two products bracket");
    return result;
}

// PROVER: the floor square root sqrtCVL returns, bracketed by its two squares in place of the ghost's axioms
override function sqrtCVL(uint256 a) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    uint256 root;
    require(root * root <= a && (root + 1) * (root + 1) > a, "SAFE: the one integer the two squares bracket");
    return root;
}
