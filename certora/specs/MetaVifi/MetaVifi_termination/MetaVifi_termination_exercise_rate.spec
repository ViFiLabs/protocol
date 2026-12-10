// A termination's exercise and the protocol rate. Own file: mulDiv bracketed by its two products.

import "../../shared/math.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../setup/termination/MetaVifi_termination_exercise_slice_definitions.spec";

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

// MV-UT-125: a termination's exercise, at the rate it reads, never lowers the protocol rate.
// NOTE: Proved on a copy of the lines, checked by a script, not on the function.
rule utMvTerminationExerciseNeverLowersTheProtocolRate(env e, bytes32 id, uint256 rate) {
    requireExerciseLegsOverThisCore(id);
    address ft = _Exercise.fiatTokenOf(id);
    address rt = _Exercise.redemptionTokenOf(id);
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];

    _Exercise.exercise(e, id, rate);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];
    assert(rate * redemptionBefore <= fiatBefore * 10^18 && fiatBefore * 10^18 < (rate + 1) * redemptionBefore
        => fiatAfter * redemptionBefore >= fiatBefore * redemptionAfter,
        "the exercise never leaves less FT behind each RT");
}

// MV-UT-126: a termination's exercise lifts the protocol rate by under one token plus its burn, over the RT left.
// NOTE: Proved on a copy of the lines, checked by a script, not on the function.
rule utMvTerminationExerciseRaisesTheProtocolRateByUnderOneTokenPlusItsBurn(env e, bytes32 id, uint256 rate) {
    requireExerciseLegsOverThisCore(id);
    address ft = _Exercise.fiatTokenOf(id);
    address rt = _Exercise.redemptionTokenOf(id);
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];

    _Exercise.exercise(e, id, rate);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];
    mathint burned = redemptionBefore - redemptionAfter;
    assert(rate * redemptionBefore <= fiatBefore * 10^18 && fiatBefore * 10^18 < (rate + 1) * redemptionBefore
        && redemptionAfter > 0
        => fiatAfter * 10^18 * redemptionBefore
            < fiatBefore * 10^18 * redemptionAfter + (burned + 10^18) * redemptionBefore,
        "the rate gains under the burn plus one token over the tokens left");
}
