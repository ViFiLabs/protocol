// The pool leg and the exact-in exit of the MetaVifi math slice exit split spec, which imports this file.

// UNSAFE: an exact-out swap of x RT costs ceil(yF * x / (xR - x)) on the curve reserves, though v4 can charge more
function mvSlicePoolLegCVL(mathint x, mathint xR, mathint yF) returns mathint {
    return (yF * x + xR - x - 1) / (xR - x);
}

// One exact-in exit as VARQLib's door runs it: the rate off the supplies, the size, the pool leg and the burn with
// the door's refusals; it returns whether the door accepts, the size, and the reserves and supplies it leaves.
function mvSliceExitCVL(env e, mathint exitF, mathint xR, mathint yF, mathint sF, mathint sR)
    returns (bool, mathint, mathint, mathint, mathint, mathint)
{
    if (sR == 0) {
        return (false, 0, xR, yF, sF, sR);
    }
    mathint pR = sF * 10^18 / sR;
    requireMathSliceOptimalR(require_uint256(exitF), require_uint256(xR), require_uint256(yF), require_uint256(pR));
    mathint size = _MetaVifiMath.optimalR(e, require_uint256(exitF), require_uint256(xR), require_uint256(yF),
        require_uint256(pR));
    if (size >= xR || size > sR) {
        return (false, size, xR, yF, sF, sR);
    }
    mathint leg = mvSlicePoolLegCVL(size, xR, yF);
    mathint burn = size * pR / 10^18;
    bool accepted = leg <= exitF && exitF - leg >= burn && burn <= sF;
    return (accepted, size, xR - size, yF + leg, sF - burn, sR - size);
}
