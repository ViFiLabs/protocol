// Two exact-in exits redeem no more USDC than one of their sum. Own file: its own exit split definitions file.

import "../MetaVifi_math/MetaVifi_math_slice.spec";
import "../setup/math/MetaVifi_math_slice_exit_split_definitions.spec";

// --- high_level ---

// MV-HL-225: splitting an exact-in exit in two back-to-back exits never redeems more USDC.
// NOTE: USDC only: near the double root a split can buy more RT, by rounding.
rule hlMvTwoExitsBackToBackRedeemNoMoreUsdcThanTheirSum(env e, uint256 f1, uint256 f2, uint256 xR, uint256 yF,
    uint256 sF, uint256 sR)
{
    bool okWhole; mathint sizeWhole; mathint xW; mathint yW; mathint fW; mathint rW;
    okWhole, sizeWhole, xW, yW, fW, rW = mvSliceExitCVL(e, f1 + f2, xR, yF, sF, sR);
    bool okFirst; mathint sizeFirst; mathint x1; mathint y1; mathint s1; mathint r1;
    okFirst, sizeFirst, x1, y1, s1, r1 = mvSliceExitCVL(e, f1, xR, yF, sF, sR);
    bool okSecond; mathint sizeSecond; mathint x2; mathint y2; mathint s2; mathint r2;
    okSecond, sizeSecond, x2, y2, s2, r2 = mvSliceExitCVL(e, f2, x1, y1, s1, r1);

    assert(okWhole && okFirst && okSecond => sizeFirst / 10^12 + sizeSecond / 10^12 <= sizeWhole / 10^12,
        "the split's dollars stay within the one exit's");
}
