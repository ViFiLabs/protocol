// How far below the most it can afford an exact-in exit buys. Own file: its own exit dust and exit split definitions files.

import "../setup/math/MetaVifi_math_slice_exit_dust_definitions.spec";

// --- high_level ---

// MV-HL-269: an accepted exit's uncut size falls short of its best only by the root's rounding.
// NOTE: That rounding is at most 2e18/pR + 2 RT wei.
// UNSAFE: the size is the root, not the code's cut of it; we lose the cut, which buys up to 1e12 RT wei fewer
rule hlMvAnAcceptedExitFallsShortOfItsBestSizeByAtMostTheRootsRounding(env e, uint256 exitF, uint256 xR, uint256 yF,
    uint256 pR)
{
    requireMathSliceOptimalR(exitF, xR, yF, pR);
    require(yF >= 10^18, "SCOPE: a pool holding at least one whole fiat token, away from the double root");
    require(pR > 0, "SAFE: the exit refuses a zero rate, so no exit is accepted there, and the bound divides by it");

    bool accepted;
    mathint size;
    accepted, size = mvSliceExitSizeCVL(e, exitF, xR, yF, pR);
    mathint next = size + 2 * 10^18 / pR + 3;

    assert(accepted => !mvSliceExitAffordableCVL(next, exitF, xR, yF, pR),
        "an exit falls short of the most it can afford by at most its root's rounding");
}

// --- reachability ---

// MV-RC-91: an accepted exit, uncut, can park more FT than one more RT wei costs.
rule rcMvAnAcceptedExitAtAHeldRateCanParkMoreThanOneMoreRtWeisCost(env e, uint256 exitF, uint256 xR, uint256 yF,
    uint256 pR)
{
    requireMathSliceOptimalR(exitF, xR, yF, pR);
    require(yF >= 10^18, "SCOPE: a pool holding at least one whole fiat token, away from the double root");
    require(pR >= 10^17, "SCOPE: a rate of at least a tenth of a fiat token per redemption token");

    bool accepted;
    mathint dust;
    mathint bound;
    accepted, dust, bound = mvSliceExitDustCVL(e, exitF, xR, yF, pR);

    satisfy(accepted && dust > bound, "at a held rate an exit can park more than what one more redemption wei costs");
}
