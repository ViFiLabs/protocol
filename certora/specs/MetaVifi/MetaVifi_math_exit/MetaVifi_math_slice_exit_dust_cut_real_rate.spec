// What an exact-in exit cut to whole dollars can park at a real rate. Own file: its own conf runs it alone.

import "../setup/math/MetaVifi_math_slice_exit_cut_definitions.spec";

// --- reachability ---

// MV-RC-243: at a real rate an accepted exit of at least one dollar can park over a million times what one more RT
// wei costs.
// NOTE: The root should round off only a few RT wei here (the cut file's allowance, unproved), leaving the rest to the
// fixed VARQLib._exit's cut to a multiple of 1e12; dust and bound are mvSliceCutExitDustCVL's, size made visible.
rule rcMvACutExitAtARealRateCanParkWhatAMillionMoreRtWeiCost(env e, uint256 exitF, uint256 xR, uint256 yF,
    uint256 pR)
{
    requireMathSliceOptimalR(exitF, xR, yF, pR);
    require(yF >= 10^18, "SCOPE: a pool holding at least one whole fiat token, away from the double root");
    require(xR >= 10^18, "SCOPE: a pool holding at least one whole redemption token, not a drained pool");
    require(pR >= 10^18 && pR <= 10 * 10^18, "SCOPE: a rate of one to ten fiat tokens per redemption token");

    mathint root = _MetaVifiMath.optimalR(e, exitF, xR, yF, pR);
    mathint size = mvSliceCutSizeCVL(root);
    mathint leg = mvSlicePoolLegCVL(size, xR, yF);
    mathint burn = size * pR / 10^18;
    bool accepted = size + 1 < xR && leg <= exitF && exitF - leg >= burn;
    mathint dust = exitF - leg - burn;
    mathint bound = (mvSlicePoolLegCVL(size + 1, xR, yF) - leg) + ((size + 1) * pR / 10^18 - burn);

    satisfy(accepted && size > 0 && bound > 0 && dust > 10^6 * bound,
        "at a real rate an exit of a dollar or more can park more than what a million more redemption wei cost");
}
