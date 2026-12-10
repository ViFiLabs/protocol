// Whether a mint from above the oracle rate issues no more RT than holds the protocol rate. Own file: by topic only.

import "../MetaVifi_math/MetaVifi_math_slice.spec";

// --- unit_tests ---

// MV-UT-207: from above the oracle rate, a mint issues no more redemption tokens than keep the protocol rate at it.
// NOTE: The fiat leg is the dollars at the oracle rate and the protocol rate is lambda times it, so it reads in RT.
rule utMvAMintFromAboveTheOracleRateIssuesNoMoreRedemptionThanHoldsIt(env e, uint256 deltaU, uint256 lam,
    uint256 budget, uint256 sR) {
    requireMathSliceFundedR(deltaU, lam, budget);
    require(sR <= MAX_INPUT_MATH_SLICE(), "UNSAFE: the redemption supply fits 128 bits");

    uint256 issued = _MetaVifiMath.fundedR(e, deltaU, lam, budget, sR);

    assert(to_mathint(lam) > WAD() => (sR + issued) * WAD() <= lam * sR + deltaU * WAD() + WAD(),
        "from above, the RT after a mint stays at most the fiat after it over the oracle rate, within one RT unit");
}
