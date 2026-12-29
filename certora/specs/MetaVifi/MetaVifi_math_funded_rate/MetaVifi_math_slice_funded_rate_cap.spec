// A mint's RT leg against its dollars times the funding rate and the oracle rate. Own file: by topic only.

import "../MetaVifi_math/MetaVifi_math_slice.spec";

// MV-HL-228: a mint issues at most lambda RT per funded dollar, and one per other dollar.
// NOTE: On the fixed code lambda prices the dollars up to the RT supply; the dollars past it mint at par.
rule hlMvTheFundedRedemptionIsAtMostTheDollarsTimesTheFundingRate(env e, uint256 deltaU, uint256 lam, uint256 budget,
    uint256 sR) {
    requireMathSliceFundedR(deltaU, lam, budget);

    uint256 issued = _MetaVifiMath.fundedR(e, deltaU, lam, budget, sR);

    // the dollars lambda prices: the part up to the RT supply (VARQMath.fundedR's funded)
    mathint funded = deltaU < sR ? deltaU : sR;
    assert(issued * WAD() <= funded * lam + (deltaU - funded) * WAD(),
        "the RT minted never passes the funded dollars times lambda plus the rest at par");
}

// MV-HL-236: below par, funded dollars mint RT at lambda and the rest at par, rounded down.
// NOTE: On the fixed code lambda prices the dollars up to the RT supply; the dollars past it mint at par.
// UNSAFE: its example is borrowed, at a rate of exactly 1, read, not run; it mints nothing; we lose one at lower rates
rule hlMvAFundedRedemptionBelowParIsTheDollarsTimesTheFundingRate(env e, uint256 deltaU, uint256 lam,
    uint256 budget, uint256 sR) {
    requireMathSliceFundedR(deltaU, lam, budget);

    uint256 issued = _MetaVifiMath.fundedR(e, deltaU, lam, budget, sR);

    // the dollars lambda prices: the part up to the RT supply (VARQMath.fundedR's funded); the rest at par
    mathint funded = deltaU < sR ? deltaU : sR;
    mathint exactTimesWad = funded * lam + (deltaU - funded) * WAD();
    assert(to_mathint(lam) <= WAD() => issued * WAD() <= exactTimesWad && issued * WAD() + WAD() > exactTimesWad,
        "below par the RT minted is the funded dollars times lambda, rounded down, plus the rest at par");
}

// --- high_level ---

// MV-HL-287: at or below the oracle rate, a mint issues enough RT to stay there.
// NOTE: Within one RT unit, in RT: the fiat leg is the dollars at the oracle rate, the protocol rate lambda times it.
// UNSAFE: its example is borrowed, at a rate of exactly 1, read, not run; it mints nothing; we lose one at lower rates
rule hlMvAMintFromBelowTheOracleRateIssuesTheRedemptionThatHoldsIt(env e, uint256 deltaU, uint256 lam,
    uint256 budget, uint256 sR) {
    requireMathSliceFundedR(deltaU, lam, budget);
    require(sR <= MAX_INPUT_MATH_SLICE(), "UNSAFE: the redemption supply fits 128 bits");

    uint256 issued = _MetaVifiMath.fundedR(e, deltaU, lam, budget, sR);

    assert(to_mathint(lam) <= WAD() => lam * sR + deltaU * WAD() <= (sR + issued) * WAD() + WAD(),
        "from below, the fiat after a mint stays at most the oracle rate times the RT after it, within one RT unit");
}

// MV-HL-289: from above the oracle rate, a mint never issues enough RT to fall below it.
// NOTE: Within one RT unit, in RT: the fiat leg is the dollars at the oracle rate, the protocol rate lambda times it.
rule hlMvAMintFromAboveTheOracleRateIssuesNoMoreRedemptionThanHoldsIt(env e, uint256 deltaU, uint256 lam,
    uint256 budget, uint256 sR) {
    requireMathSliceFundedR(deltaU, lam, budget);
    require(sR <= MAX_INPUT_MATH_SLICE(), "UNSAFE: the redemption supply fits 128 bits");

    uint256 issued = _MetaVifiMath.fundedR(e, deltaU, lam, budget, sR);

    assert(to_mathint(lam) > WAD() => (sR + issued) * WAD() <= lam * sR + deltaU * WAD() + WAD(),
        "from above, the RT after a mint stays at most the fiat after it over the oracle rate, within one RT unit");
}
