// Two exact-in exits cut to raw USDC units redeem no more than one of their sum. Own file: its run file imports it.

import "../setup/math/MetaVifi_math_slice_exit_cut_definitions.spec";

// --- high_level ---

// MV-HL-225b: two cut exits in a row redeem no more USDC than one of their sum.
// NOTE: USDC only, as the audited split rule: each exit sized as the fixed VARQLib._exit cuts it, on the slice's
// pool leg.
rule hlMvTwoCutExitsBackToBackRedeemNoMoreUsdcThanTheirSum(env e, uint256 f1, uint256 f2, uint256 xR, uint256 yF,
    uint256 sF, uint256 sR)
{
    bool okWhole; mathint sizeWhole; mathint xW; mathint yW; mathint fW; mathint rW;
    okWhole, sizeWhole, xW, yW, fW, rW = mvSliceCutExitCVL(e, f1 + f2, xR, yF, sF, sR);
    bool okFirst; mathint sizeFirst; mathint x1; mathint y1; mathint s1; mathint r1;
    okFirst, sizeFirst, x1, y1, s1, r1 = mvSliceCutExitCVL(e, f1, xR, yF, sF, sR);
    bool okSecond; mathint sizeSecond; mathint x2; mathint y2; mathint s2; mathint r2;
    okSecond, sizeSecond, x2, y2, s2, r2 = mvSliceCutExitCVL(e, f2, x1, y1, s1, r1);

    assert(okWhole && okFirst && okSecond => sizeFirst / 10^12 + sizeSecond / 10^12 <= sizeWhole / 10^12,
        "the split's cut exits stay within the one exit's dollars");
}
