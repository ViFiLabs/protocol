// Whether a mint from below the oracle rate issues the RT that keeps the protocol rate at it. Own file: by topic only.

import "../MetaVifi_math/MetaVifi_math_slice.spec";

// --- unit_tests ---

// MV-UT-205: from at or below the oracle rate, a mint issues the redemption tokens that keep the protocol rate at it.
// NOTE: The fiat leg is the dollars at the oracle rate and the protocol rate is lambda times it, so it reads in RT.
rule utMvAMintFromBelowTheOracleRateIssuesTheRedemptionThatHoldsIt(env e, uint256 deltaU, uint256 lam,
    uint256 budget, uint256 sR) {
    requireMathSliceFundedR(deltaU, lam, budget);
    require(sR <= MAX_INPUT_MATH_SLICE(), "UNSAFE: the redemption supply fits 128 bits");

    uint256 issued = _MetaVifiMath.fundedR(e, deltaU, lam, budget, sR);

    assert(to_mathint(lam) <= WAD() => lam * sR + deltaU * WAD() <= (sR + issued) * WAD() + WAD(),
        "from below, the fiat after a mint stays at most the oracle rate times the RT after it, within one RT unit");
}
