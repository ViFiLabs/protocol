// A mint from at or below the oracle rate, its roundings proved apart. Own file: its own mulDiv model.

import "../../shared/math.spec";
import "../../shared/libraries/VARQMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/currency/MetaVifi_mint_legs_slice_definitions.spec";
import "../setup/currency/MetaVifi_mint_legs_slice_rate_rounding_definitions.spec";

// PROVER: any answer, the same for the same operands and rounding, so it covers the exact quotient and divides nothing
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    return ghostMintLegsQuotient(numerator, multiplier, denominator, roundingUp);
}

// --- high_level ---

// MV-HL-248g: a mint from at or below the oracle rate ends past it only by rounding.
// NOTE: On MintLib.mintLegs alone, the one supply move of an expansion and of a depth addition.
rule hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateEndsPastItOnlyByRounding(env e, bytes32 id, uint256 usdcIn) {
    address ft = _MintLegs.ftOf(id);
    address rt = _MintLegs.rtOf(id);
    mathint rate = ghostOgCvlRate256[_MintLegs.rateSourceOf(id)][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];

    _MintLegs.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];

    // the quotients the code took; at a funding rate of exactly one it cuts nothing and takes none for the cut
    mathint minted = usdcIn * 10^12;
    mathint funded = minted < redemptionBefore ? minted : redemptionBefore;
    mathint price = ghostMintLegsQuotient(fiatBefore, 10^18, redemptionBefore, false);
    mathint funding = ghostMintLegsQuotient(price, 10^18, rate, false);
    mathint cut = funding == 10^18 ? 0 : ghostMintLegsQuotient(funded, 10^18 - funding, 10^18, true);
    mathint fiatLeg = ghostMintLegsQuotient(minted, rate, 10^18, false);
    require(MINT_FROM_BELOW_FUNDS_AT_MOST_PAR(fiatBefore, redemptionBefore, rate, funding),
        "PROVED: hlMvAMintFromBelowKeepsItsClaimByItsRoundings");
    require(MINT_FROM_BELOW_KEEPS_THE_CLAIM(fiatBefore, redemptionBefore, rate, usdcIn, fiatLeg, cut, fiatAfter,
        redemptionAfter), "PROVED: hlMvAMintFromBelowKeepsItsClaimByItsRoundings");

    assert(fiatBefore * 10^18 <= rate * redemptionBefore
        => MINT_PASSES_ONLY_BY_ROUNDING(fiatAfter, redemptionAfter, rate, usdcIn),
        "from at or below the rate a mint ends past it only by rounding");
}
