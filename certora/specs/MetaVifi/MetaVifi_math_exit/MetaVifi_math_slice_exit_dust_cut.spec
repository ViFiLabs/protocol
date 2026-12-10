// How far below the most it can afford an exact-in exit cut to whole dollars buys. Own file: its run file brings these rules in.

import "../setup/math/MetaVifi_math_slice_exit_cut_definitions.spec";

// --- unit_tests ---

// MV-UT-161b: an accepted exit cut to whole dollars buys at most 2e18/pR + 2 + 1e12 RT wei below what it affords.
// NOTE: The allowance's 1e12 is the cut's own (the fixed VARQLib._exit); the root's bound as written does not hold
// of the fixed code, whose cut buys up to 1e12 RT wei fewer than the root.
rule utMvAnAcceptedCutExitFallsShortOfItsBestSizeByAtMostTheRootsRoundingAndOneDollar(env e, uint256 exitF,
    uint256 xR, uint256 yF, uint256 pR)
{
    requireMathSliceOptimalR(exitF, xR, yF, pR);
    require(yF >= 10^18, "SCOPE: a pool holding at least one whole fiat token, away from the double root");
    require(pR > 0, "SAFE: the exit refuses a zero rate, so no exit is accepted there, and the bound divides by it");

    bool accepted;
    mathint size;
    accepted, size = mvSliceCutExitSizeCVL(e, exitF, xR, yF, pR);
    mathint next = size + 2 * 10^18 / pR + 3 + 10^12;

    assert(accepted => !mvSliceExitAffordableCVL(next, exitF, xR, yF, pR),
        "a cut exit falls short of the most it can afford by at most its root's rounding and one dollar");
}

// --- reachability ---

// MV-RC-91b: an exit cut to whole dollars at a held rate can park more than the FT one more RT wei costs.
rule rcMvAnAcceptedCutExitAtAHeldRateCanParkMoreThanOneMoreRtWeisCost(env e, uint256 exitF, uint256 xR, uint256 yF,
    uint256 pR)
{
    requireMathSliceOptimalR(exitF, xR, yF, pR);
    require(yF >= 10^18, "SCOPE: a pool holding at least one whole fiat token, away from the double root");
    require(pR >= 10^17, "SCOPE: a rate of at least a tenth of a fiat token per redemption token");

    bool accepted;
    mathint dust;
    mathint bound;
    accepted, dust, bound = mvSliceCutExitDustCVL(e, exitF, xR, yF, pR);

    satisfy(accepted && dust > bound,
        "at a held rate a cut exit can park more than what one more redemption wei costs");
}
