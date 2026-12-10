// Below par, a mint's RT leg is its funded dollars times the rate, rounded down, plus the rest at par. Own file: by topic only.

import "../MetaVifi_math/MetaVifi_math_slice.spec";

// MV-UT-116: below par, a mint's redemption leg is its funded dollars times lambda, rounded down, plus the rest at par.
// NOTE: On the fixed code lambda prices the dollars up to the RT supply; the dollars past it mint at par.
rule utMvAFundedRedemptionBelowParIsTheDollarsTimesTheFundingRate(env e, uint256 deltaU, uint256 lam,
    uint256 budget, uint256 sR) {
    requireMathSliceFundedR(deltaU, lam, budget);

    uint256 issued = _MetaVifiMath.fundedR(e, deltaU, lam, budget, sR);

    // the dollars lambda prices: the part up to the RT supply (VARQMath.fundedR's funded); the rest at par
    mathint funded = deltaU < sR ? deltaU : sR;
    mathint exactTimesWad = funded * lam + (deltaU - funded) * WAD();
    assert(to_mathint(lam) <= WAD() => issued * WAD() <= exactTimesWad && issued * WAD() + WAD() > exactTimesWad,
        "below par the RT minted is the funded dollars times lambda, rounded down, plus the rest at par");
}
