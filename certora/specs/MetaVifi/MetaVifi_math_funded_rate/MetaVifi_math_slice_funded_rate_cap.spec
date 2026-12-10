// A mint's RT leg is at most its dollars times the funding rate. Own file: by topic only; it could join math_slice_genesis.

import "../MetaVifi_math/MetaVifi_math_slice.spec";

// MV-UT-108: a mint's redemption leg is at most its funded dollars times the funding rate, the rest at par.
// NOTE: On the fixed code lambda prices the dollars up to the RT supply; the dollars past it mint at par.
rule utMvTheFundedRedemptionIsAtMostTheDollarsTimesTheFundingRate(env e, uint256 deltaU, uint256 lam, uint256 budget,
    uint256 sR) {
    requireMathSliceFundedR(deltaU, lam, budget);

    uint256 issued = _MetaVifiMath.fundedR(e, deltaU, lam, budget, sR);

    // the dollars lambda prices: the part up to the RT supply (VARQMath.fundedR's funded)
    mathint funded = deltaU < sR ? deltaU : sR;
    assert(issued * WAD() <= funded * lam + (deltaU - funded) * WAD(),
        "the RT minted never passes the funded dollars times lambda plus the rest at par");
}
