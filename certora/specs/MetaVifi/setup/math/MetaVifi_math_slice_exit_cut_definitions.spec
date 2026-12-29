// The fixed code's exit function, for the math slice's cut specs, which import this file: the size cut as the fixed
// VARQLib._exit cuts it, to whole raw USDC units one wei under ExitMath.optimalR's root.

import "MetaVifi_math_slice_exit_dust_definitions.spec";

// The fixed exit's size from a root: whole raw USDC units one wei under it, zero from a zero root.
function mvSliceCutSizeCVL(mathint root) returns mathint {
    return root > 0 ? ((root - 1) / 10^12) * 10^12 : 0;
}

// One exact-in exit as the fixed code runs it, mvSliceExitCVL with the size cut: whether it accepts, the size,
// and the reserves and supplies it leaves.
function mvSliceCutExitCVL(env e, mathint exitF, mathint xR, mathint yF, mathint sF, mathint sR)
    returns (bool, mathint, mathint, mathint, mathint, mathint)
{
    if (sR == 0) {
        return (false, 0, xR, yF, sF, sR);
    }
    mathint pR = sF * 10^18 / sR;
    requireMathSliceOptimalR(require_uint256(exitF), require_uint256(xR), require_uint256(yF), require_uint256(pR));
    mathint root = _MetaVifiMath.optimalR(e, require_uint256(exitF), require_uint256(xR), require_uint256(yF),
        require_uint256(pR));
    mathint size = mvSliceCutSizeCVL(root);
    if (size >= xR || size > sR) {
        return (false, size, xR, yF, sF, sR);
    }
    mathint leg = mvSlicePoolLegCVL(size, xR, yF);
    mathint burn = size * pR / 10^18;
    bool accepted = leg <= exitF && exitF - leg >= burn && burn <= sF;
    return (accepted, size, xR - size, yF + leg, sF - burn, sR - size);
}

// One exact-in exit's cut size, and whether the fixed code accepts it on the slice's pool leg.
function mvSliceCutExitSizeCVL(env e, mathint exitF, mathint xR, mathint yF, mathint pR) returns (bool, mathint) {
    mathint root = _MetaVifiMath.optimalR(e, require_uint256(exitF), require_uint256(xR), require_uint256(yF),
        require_uint256(pR));
    mathint size = mvSliceCutSizeCVL(root);
    return (mvSliceExitAffordableCVL(size, exitF, xR, yF, pR), size);
}

// One exact-in exit's parked dust at the cut size and its one-wei bound, as mvSliceExitDustCVL takes them at the root.
function mvSliceCutExitDustCVL(env e, mathint exitF, mathint xR, mathint yF, mathint pR)
    returns (bool, mathint, mathint)
{
    mathint root = _MetaVifiMath.optimalR(e, require_uint256(exitF), require_uint256(xR), require_uint256(yF),
        require_uint256(pR));
    mathint size = mvSliceCutSizeCVL(root);
    if (size + 1 >= xR) {
        return (false, 0, 0);
    }
    mathint leg = mvSlicePoolLegCVL(size, xR, yF);
    mathint burn = size * pR / 10^18;
    bool accepted = leg <= exitF && exitF - leg >= burn;
    mathint bound = (mvSlicePoolLegCVL(size + 1, xR, yF) - leg) + ((size + 1) * pR / 10^18 - burn);
    return (accepted, exitF - leg - burn, bound);
}
