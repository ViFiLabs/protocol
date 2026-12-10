import "../../MetaVifi_math/MetaVifi_math_slice.spec";
import "MetaVifi_math_slice_exit_split_definitions.spec";

// One exact-in exit's parked dust and its bound, on the slice's pool leg: (accepted, dust, the cost of one more RT wei
// on the pool leg plus its exercise leg), the function accepting when the leg and the burn fit what the holder gives.
function mvSliceExitDustCVL(env e, mathint exitF, mathint xR, mathint yF, mathint pR) returns (bool, mathint, mathint) {
    mathint size = _MetaVifiMath.optimalR(e, require_uint256(exitF), require_uint256(xR), require_uint256(yF),
        require_uint256(pR));
    if (size + 1 >= xR) {
        return (false, 0, 0);
    }
    mathint leg = mvSlicePoolLegCVL(size, xR, yF);
    mathint burn = size * pR / 10^18;
    bool accepted = leg <= exitF && exitF - leg >= burn;
    mathint bound = (mvSlicePoolLegCVL(size + 1, xR, yF) - leg) + ((size + 1) * pR / 10^18 - burn);
    return (accepted, exitF - leg - burn, bound);
}

// One exact-in exit's size on the real optimalR, and whether it is accepted on the slice's pool leg: the leg and
// the burn fit what the holder gives.
function mvSliceExitSizeCVL(env e, mathint exitF, mathint xR, mathint yF, mathint pR) returns (bool, mathint) {
    mathint size = _MetaVifiMath.optimalR(e, require_uint256(exitF), require_uint256(xR), require_uint256(yF),
        require_uint256(pR));
    return (mvSliceExitAffordableCVL(size, exitF, xR, yF, pR), size);
}

// Whether x RT wei fit exitF on the slice's pool leg and burn; none from the pool's last wei on, where the leg would
// divide by nothing.
function mvSliceExitAffordableCVL(mathint x, mathint exitF, mathint xR, mathint yF, mathint pR) returns bool {
    if (x + 1 >= xR) {
        return false;
    }
    return mvSlicePoolLegCVL(x, xR, yF) + x * pR / 10^18 <= exitF;
}
