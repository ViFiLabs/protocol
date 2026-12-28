// How far below its best size an exact-in exit cut to whole raw USDC units buys. Own file: its run file imports it.

import "../setup/math/MetaVifi_math_slice_exit_cut_definitions.spec";

// --- high_level ---

// MV-HL-269b: a cut exit falls short of its best only by root rounding and the cut.
// NOTE: At most 2e18/pR + 2 + 1e12 RT wei in all. The 1e12 is the cut's own (the fixed VARQLib._exit), which buys
// up to that much less than the root.
rule hlMvAnAcceptedCutExitFallsShortOfItsBestSizeByAtMostTheRootsRoundingAndOneDollar(env e, uint256 exitF,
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
        "a cut exit falls short of the most it can afford by at most its root's rounding and one raw USDC unit");
}

// --- reachability ---

// MV-RC-91b: an exit cut to raw USDC units can park more than another RT wei costs.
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
