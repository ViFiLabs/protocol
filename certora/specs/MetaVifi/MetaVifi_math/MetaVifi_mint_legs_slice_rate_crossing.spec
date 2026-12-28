// A mint from below or at the oracle rate never ends past or below it. Own file: the mint legs harness alone.

import "../../shared/math.spec";
import "../../shared/libraries/VARQMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/currency/MetaVifi_mint_legs_slice_definitions.spec";

// --- high_level ---

// MV-HL-248d: a mint from below the oracle rate ends past it only by rounding.
// NOTE: hlMvAMintFromBelowTheOracleRateNeverCarriesTheProtocolRatePastIt on MintLib.mintLegs alone, no core.
// NOTE: Proved on this step alone, from any supplies and rate. Its example is one start and one mint of 1,000 USDC.
rule hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateNeverEndsPastIt(env e, bytes32 id, uint256 usdcIn) {
    address ft = _MintLegs.ftOf(id);
    address rt = _MintLegs.rtOf(id);
    require(to_mathint(_MintLegs.rateSourceOf(id)) > 65535,
        "SCOPE: the currency's rate source is a deployed contract, not address zero or a precompile");
    mathint rate = ghostOgCvlRate256[_MintLegs.rateSourceOf(id)][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];
    require(fiatBefore * 10^18 < rate * redemptionBefore,
        "SCOPE: a protocol rate below the oracle rate, the claim's own case; it says nothing at or above it");

    _MintLegs.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];
    assert(fiatAfter * 10^18 <= rate * (redemptionAfter + 1) + usdcIn * 10^12 * (10^18 + rate) / 10^18,
        "from below the rate a mint never ends past it");
}

// MV-HL-248e: a mint from below, within the redemption supply, ends past the rate only by rounding.
// NOTE: hlMvAMintFromBelowWithinTheRedemptionSupplyNeverCarriesTheProtocolRatePastIt on the mint legs alone.
// NOTE: Proved on this step alone, from any supplies and rate. Its example is one start and one mint of 1,000 USDC.
rule hlMvOnTheMintLegsSliceAMintFromBelowWithinTheRedemptionSupplyNeverEndsPastTheRate(env e, bytes32 id,
    uint256 usdcIn)
{
    address ft = _MintLegs.ftOf(id);
    address rt = _MintLegs.rtOf(id);
    require(to_mathint(_MintLegs.rateSourceOf(id)) > 65535,
        "SCOPE: the currency's rate source is a deployed contract, not address zero or a precompile");
    mathint rate = ghostOgCvlRate256[_MintLegs.rateSourceOf(id)][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];
    require(usdcIn * 10^12 <= redemptionBefore,
        "SCOPE: an addition within the pre-trade redemption supply");
    require(fiatBefore * 10^18 < rate * redemptionBefore,
        "SCOPE: a protocol rate below the oracle rate, the claim's own case; it says nothing at or above it");

    _MintLegs.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];
    assert(fiatAfter * 10^18 <= rate * (redemptionAfter + 1) + usdcIn * 10^12 * (10^18 + rate) / 10^18,
        "from below the rate a mint never ends past it");
}

// MV-HL-248f: a mint from below, over the redemption supply, ends past the rate only by rounding.
// NOTE: hlMvAMintFromBelowPastTheRedemptionSupplyNeverCarriesTheProtocolRatePastIt on the mint legs alone.
rule hlMvOnTheMintLegsSliceAMintFromBelowPastTheRedemptionSupplyNeverEndsPastTheRate(env e, bytes32 id,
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

// MV-HL-308: a mint at parity leaves the protocol rate below the oracle rate only by rounding.
rule hlMvOnTheMintLegsSliceAMintAtParityNeverEndsBelowTheRate(env e, bytes32 id, uint256 usdcIn) {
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
