import "../../MetaVifi_math/MetaVifi_math_slice.spec";

// CoreLib.lambda with every branch, its stale flag and short headroom free: one on a stale rate, one for a subsidy the
// headroom cannot back, else the protocol rate over the oracle rate, two floored mulDivs.
function mvSliceLambdaCVL(mathint f0, mathint r0, mathint oR, bool stale, bool headroomShort) returns mathint {
    if (stale) {
        return 10^18;
    }
    mathint fr = (f0 * 10^18 / r0) * 10^18 / oR;
    if (fr > 10^18 && headroomShort) {
        return 10^18;
    }
    return fr;
}
