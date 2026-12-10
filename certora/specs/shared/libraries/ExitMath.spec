// ExitMath's exit sizing: input refusals restated, the root free but deterministic per input, its overflow answered.

import "../math.spec";

methods {
    // UNSAFE: past the refusals, a fixed but free function of the inputs; a denominator past 256 bits is answered
    function ExitMath.optimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal returns (uint256)
        => optimalRExitMathCVL(exitF, xR, yF, pR);
}

// The fixed point unit of the library, WAD
definition WAD_EXITMATH() returns mathint = 10^18;

// Calls the summary answered, so a sanity rule can show it reached the bytecode
persistent ghost mathint ghostExitMathHits;

// The redemption tokens optimalR returns for each input that passes its refusals
persistent ghost ghostOptimalR(uint256, uint256, uint256, uint256) returns uint256;

function optimalRExitMathCVL(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) returns uint256 {
    ghostExitMathHits = ghostExitMathHits + 1;
    if (pR == 0) {
        revert("ZeroRate");
    }
    if (exitF == 0) {
        return 0;
    }
    // _root's three terms at 1e18 scale, then twice the exit's; its shifted denominator sums under 2^123 and never
    // overflows; the denominator scaled back is answered past 256 bits.
    if (to_mathint(exitF) * WAD_EXITMATH() > max_uint256 || to_mathint(yF) * WAD_EXITMATH() > max_uint256
        || to_mathint(pR) * to_mathint(xR) > max_uint256) {
        revert("a term at 1e18 scale overflows");
    }
    if (2 * to_mathint(exitF) * WAD_EXITMATH() > max_uint256) {
        revert("twice the scaled exit overflows");
    }
    return ghostOptimalR(exitF, xR, yF, pR);
}
