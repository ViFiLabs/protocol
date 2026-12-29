// An exit is at most the exact smaller root, and at most what its fiat buys at spot. Own file: by topic only.

import "../MetaVifi_math/MetaVifi_math_slice.spec";

// --- high_level ---

// MV-HL-249: an exit's size is at most the exact smaller root of its equation.
// NOTE: The equation is the exit's times (xR - R) * 1e18.
rule hlMvAnExitsSizeIsAtMostTheExactSmallerRoot(env e, uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    mathint r = _MetaVifiMath.optimalR(e, exitF, xR, yF, pR);
    mathint b = 10^18 * (exitF + yF) + pR * xR;
    bool inBand = exitF <= MAX_INPUT_MATH_SLICE() && xR <= MAX_INPUT_MATH_SLICE() && yF <= MAX_INPUT_MATH_SLICE()
        && pR <= MAX_INPUT_MATH_SLICE();

    assert(inBand => pR * r * r - b * r + 10^18 * exitF * xR >= 0 && 2 * pR * r <= b,
        "the size is at most the exact smaller root");
}

// MV-HL-76: an exit's RT passes its fiat's worth at pR plus spot only by rounding.
// NOTE: Within two RT wei, the floored square root's slack; inputs the code refuses (no root) are cut. On the math
// slice: ExitMath's own body, with OZ's mulDiv and sqrt at the slice's SAFE floor summaries.
rule exitMathSizesNoExitAboveItsFiatsSpotClaim(env e, uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    // With one FT pooled the root is at least 1e18, so the floors move the size by under one wei.
    require(yF >= 10^18, "SCOPE: one FT or more pooled; MV-HL-249 shows the dust case");
    require(pR >= 10^18, "SCOPE: a protocol rate of one or more, the slack's range");

    uint256 x = _MetaVifiMath.optimalR(e, exitF, xR, yF, pR);

    assert((x - 2) * (pR * xR + yF * 10^18) <= exitF * 10^18 * xR,
        "an exit buys no more redemption tokens than its fiat pays for at the rate plus the spot");
}
