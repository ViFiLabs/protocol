// How far an exact-out exit raises the rate. Own file: by topic only; it could join high_level_exit_rate_rise_exact_in.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// The exact-out exit's rise of the protocol rate, with mulDiv bracketed by its two products in this verify spec.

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

// MV-UT-99: an exact-out exit raises the protocol rate by under one token plus its exercise, over the RT left.
// NOTE: Each mulDiv is bracketed by the two products that bind its quotient.
rule utMvTheExactOutExitRaisesTheProtocolRateByUnderOneTokenPlusItsExercise(env e, bytes32 id, uint256 usdcOut,
    uint256 rate) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads");

    _MetaVifi.exitExactOutBookStep(e, id, usdcOut, rate);

    mathint fiatSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint burned = redemptionSupplyBefore - redemptionSupplyAfter;
    assert(redemptionSupplyBefore > 0 && redemptionSupplyAfter > 0
        => fiatSupplyAfter * 10^18 * redemptionSupplyBefore
            < fiatSupplyBefore * 10^18 * redemptionSupplyAfter + (burned + 10^18) * redemptionSupplyBefore,
        "the rate gains under the exercise plus one token over the tokens left");
}
