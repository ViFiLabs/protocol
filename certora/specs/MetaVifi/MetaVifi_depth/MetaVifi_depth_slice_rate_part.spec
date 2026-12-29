// Depth removal, rate half: the rate never falls, and how far it rises. Own file: mulDiv bracketed by its two products.

import "MetaVifi_depth_slice_rate_and_headroom.spec";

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

// MV-HL-179b: the protocol rate, FT supply over RT supply, never falls in a depth removal.
// NOTE: At free values with mulDiv bracketed by its two products, which bind the quotient the shipped floor computes.
rule hlMvRemoveDepthNeverLowersTheProtocolRate(env e, bytes32 id, uint256 rOut) {
    setupPoolManager(_AirlockDepthEscrow.poolManagerOf(e));
    address ft = _AirlockDepthEscrow.fiatTokenOf(id);
    address rt = _AirlockDepthEscrow.redemptionTokenOf(id);
    require(ft != rt,
        "TRUSTED: the factory makes both legs fresh, apart from each other (ViFiFactory.createCurrency)");
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];

    _AirlockDepthEscrow.removeDepth(e, id, rOut);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];

    assert(fiatAfter * redemptionBefore >= fiatBefore * redemptionAfter,
        "a depth removal never lowers the protocol rate");
}

// MV-HL-220: a depth removal lifts the protocol rate only by rounding.
// NOTE: The rise is under (RT exercised + 1) / (RT left) raw units. Each mulDiv is bracketed by its two products.
rule hlMvRemoveDepthRaisesTheProtocolRateByUnderOneTokenPlusItsExercise(env e, bytes32 id, uint256 rOut) {
    setupPoolManager(_AirlockDepthEscrow.poolManagerOf(e));
    address ft = _AirlockDepthEscrow.fiatTokenOf(id);
    address rt = _AirlockDepthEscrow.redemptionTokenOf(id);
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];

    uint256 rExercised;
    uint256 usdcToHub;
    rExercised, usdcToHub = _AirlockDepthEscrow.removeDepth(e, id, rOut);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];

    assert(redemptionBefore > 0 && redemptionAfter > 0
        => fiatAfter * 10^18 * redemptionBefore
            < fiatBefore * 10^18 * redemptionAfter + (rExercised + 10^18) * redemptionBefore,
        "the rate gains under the exercise plus one token over the tokens left");
}
