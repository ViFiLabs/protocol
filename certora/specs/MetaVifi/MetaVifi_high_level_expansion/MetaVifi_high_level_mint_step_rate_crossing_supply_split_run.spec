// A mint from below the oracle rate, split at the redemption supply the fix prices up to. Own file: that split.

import "MetaVifi_high_level_mint_step_rate.spec";

// --- high_level ---

// MV-HL-248b: mints up to RT supply, from below the oracle rate, pass it only by rounding.
rule hlMvAMintFromBelowWithinTheRedemptionSupplyNeverCarriesTheProtocolRatePastIt(env e, bytes32 id,
    uint256 usdcIn)
{
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint rate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(usdcIn * 10^12 <= redemptionBefore,
        "SCOPE: an addition within the pre-trade redemption supply, the half this rule answers for");

    _MetaVifi.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatBefore * 10^18 < rate * redemptionBefore
        => fiatAfter * 10^18 <= rate * (redemptionAfter + 1) + usdcIn * 10^12 * (10^18 + rate) / 10^18,
        "from below the rate a mint never ends past it");
}

// MV-HL-248c: mints above RT supply, from below the oracle rate, pass it only by rounding.
// NOTE: The example's start is not real: the listed venue's freeze window is 1 second and the registration rate
// is 0. The code cannot hold it. The mint reads neither.
rule hlMvAMintFromBelowPastTheRedemptionSupplyNeverCarriesTheProtocolRatePastIt(env e, bytes32 id,
    uint256 usdcIn)
{
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint rate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(usdcIn * 10^12 > redemptionBefore,
        "SCOPE: an addition past the pre-trade redemption supply, the half this rule answers for");

    _MetaVifi.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatBefore * 10^18 < rate * redemptionBefore
        => fiatAfter * 10^18 <= rate * (redemptionAfter + 1) + usdcIn * 10^12 * (10^18 + rate) / 10^18,
        "from below the rate a mint never ends past it");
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
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}
