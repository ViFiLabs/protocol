// A mint at parity never leaves the protocol rate below the oracle rate. Own file: by topic; it could join crossing.

import "../../shared/math.spec";
import "../../shared/libraries/VARQMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/currency/MetaVifi_mint_legs_slice_definitions.spec";

// --- unit_tests ---

// MV-UT-240: a mint at parity never leaves the protocol rate below the oracle rate, but for its fiat floor.
rule utMvOnTheMintLegsSliceAMintAtParityNeverEndsBelowTheRate(env e, bytes32 id, uint256 usdcIn) {
    address ft = _MintLegs.ftOf(id);
    address rt = _MintLegs.rtOf(id);
    mathint rate = ghostOgCvlRate256[_MintLegs.rateSourceOf(id)][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];
    // parity: the floored protocol rate equals the oracle rate, so the funding rate reads exactly one
    bool atParity = rate * redemptionBefore <= fiatBefore * 10^18
        && fiatBefore * 10^18 < (rate + 1) * redemptionBefore;

    _MintLegs.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];
    assert(atParity => fiatAfter * 10^18 + 10^18 > rate * redemptionAfter,
        "at parity a mint never ends below the rate");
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
        "SAFE: the quotient, the one integer the products bracket");
    return result;
}
