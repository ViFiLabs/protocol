// Entry file for mints from below the oracle rate, from one start after a rate rise. Own file: that start.

import "MetaVifi_mint_legs_slice_rate_crossing.spec";
import "../setup/currency/MetaVifi_mint_legs_slice_registration_point_definitions.spec";

// The rate one update after the registration, 5% above the genesis rate the supplies stand at.
hook Sload address val _MintLegs.currencies[KEY bytes32 id].rateSource {
    require(ghostMvMintPointRateSource == val, "SAFE: binds the read to the currency's rate source");
    mvMintPointAddresses();
    // (config: config/ngn.config.toml zk_oracle.genesis_rate)
    require(ghostOgCvlRate256[val][id] == 1395450000000000000000,
        "SCOPE: a rate of 1,395.45, 5% above the genesis rate and inside the config's 10% band");
}

// The mint, where the code books its dollars: the escrow goes from 100,000 to 101,000 or 160,000 USDC.
hook Sstore _MintLegs.currencies[KEY bytes32 id].sU uint256 val (uint256 valOld) {
    require(valOld == 100000000000, "SCOPE: 100,000 USDC of escrow, the deployment's whole provision");
    require(val == 101000000000 || val == 160000000000,
        "SCOPE: a mint of 1,000 USDC, within the redemption supply, or of 60,000, past it");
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

// NOTE: The three rules as written, over the start above; their own run file takes any start.
use rule hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateNeverEndsPastIt;
use rule hlMvOnTheMintLegsSliceAMintFromBelowWithinTheRedemptionSupplyNeverEndsPastTheRate;
use rule hlMvOnTheMintLegsSliceAMintFromBelowPastTheRedemptionSupplyNeverEndsPastTheRate;
