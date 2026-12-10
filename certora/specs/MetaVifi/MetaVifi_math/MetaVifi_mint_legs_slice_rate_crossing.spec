// A mint from below the oracle rate never ends past it. Own file: it runs on the mint legs harness alone.

import "../../shared/math.spec";
import "../../shared/libraries/VARQMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/currency/MetaVifi_mint_legs_slice_definitions.spec";

// --- unit_tests ---

// MV-UT-138d: a mint from below the oracle rate never ends past it, but for its legs' floors.
// NOTE: utMvAMintFromBelowTheOracleRateNeverCarriesTheProtocolRatePastIt on MintLib.mintLegs alone, no core.
rule utMvOnTheMintLegsSliceAMintFromBelowTheOracleRateNeverEndsPastIt(env e, bytes32 id, uint256 usdcIn) {
    address ft = _MintLegs.ftOf(id);
    address rt = _MintLegs.rtOf(id);
    mathint rate = ghostOgCvlRate256[_MintLegs.rateSourceOf(id)][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];

    _MintLegs.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];
    assert(fiatBefore * 10^18 < rate * redemptionBefore
        => fiatAfter * 10^18 <= rate * (redemptionAfter + 1) + usdcIn * 10^12 * (10^18 + rate) / 10^18,
        "from below the rate a mint never ends past it");
}

// MV-UT-138e: a mint from below, within the redemption supply, never ends past the rate, but for its legs' floors.
// NOTE: utMvAMintFromBelowWithinTheRedemptionSupplyNeverCarriesTheProtocolRatePastIt on the mint legs alone.
rule utMvOnTheMintLegsSliceAMintFromBelowWithinTheRedemptionSupplyNeverEndsPastTheRate(env e, bytes32 id,
    uint256 usdcIn)
{
    address ft = _MintLegs.ftOf(id);
    address rt = _MintLegs.rtOf(id);
    mathint rate = ghostOgCvlRate256[_MintLegs.rateSourceOf(id)][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];
    require(usdcIn * 10^12 <= redemptionBefore,
        "SCOPE: an addition within the pre-trade redemption supply");

    _MintLegs.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];
    assert(fiatBefore * 10^18 < rate * redemptionBefore
        => fiatAfter * 10^18 <= rate * (redemptionAfter + 1) + usdcIn * 10^12 * (10^18 + rate) / 10^18,
        "from below the rate a mint never ends past it");
}

// MV-UT-138f: a mint from below, past the redemption supply, never ends past the rate, but for its legs' floors.
// NOTE: utMvAMintFromBelowPastTheRedemptionSupplyNeverCarriesTheProtocolRatePastIt on the mint legs alone.
rule utMvOnTheMintLegsSliceAMintFromBelowPastTheRedemptionSupplyNeverEndsPastTheRate(env e, bytes32 id,
    uint256 usdcIn)
{
    address ft = _MintLegs.ftOf(id);
    address rt = _MintLegs.rtOf(id);
    mathint rate = ghostOgCvlRate256[_MintLegs.rateSourceOf(id)][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];
    require(usdcIn * 10^12 > redemptionBefore,
        "SCOPE: an addition past the pre-trade redemption supply");

    _MintLegs.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];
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
        "SAFE: the quotient, the one integer the products bracket");
    return result;
}
