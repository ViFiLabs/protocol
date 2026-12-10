// Below the RT reserve, an exit is at most the exact smaller root. Own file: by topic only; it could join math_slice_genesis.

import "../MetaVifi_math/MetaVifi_math_slice.spec";

// --- unit_tests ---

// MV-UT-139: an exit's size is at most the exact smaller root of its equation, below the RT reserve.
// NOTE: The equation is the exit's times (xR - R) * 1e18.
rule utMvAnExitsSizeIsAtMostTheExactSmallerRoot(env e, uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    mathint r = _MetaVifiMath.optimalR(e, exitF, xR, yF, pR);
    mathint b = 10^18 * (exitF + yF) + pR * xR;
    bool inBand = exitF <= MAX_INPUT_MATH_SLICE() && xR <= MAX_INPUT_MATH_SLICE() && yF <= MAX_INPUT_MATH_SLICE()
        && pR <= MAX_INPUT_MATH_SLICE();

    assert(inBand => pR * r * r - b * r + 10^18 * exitF * xR >= 0 && 2 * pR * r <= b,
        "the size is at most the exact smaller root");
}
