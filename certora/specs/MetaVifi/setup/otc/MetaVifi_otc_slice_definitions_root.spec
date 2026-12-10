// The setup of the reach on the exit root's own reverts: the band's scene and reads, and the root's revert sources.

import "MetaVifi_otc_slice_definitions_band.spec";

// ExitMath.tryOptimalR surely reverts on this input: past a zero rate and a zero exit, _root's three terms at 1e18
// scale (exitF * 1e18, yF * 1e18, pR * xR), twice the scaled exit, or the denominator scaled back past 256 bits. The
// shifted denominator rounds each term and its square root up, so scaled back it is the unshifted one less at most one
// unit of 2^shift, and the shift is at most 136: this counts the last source only past 2^256 + 2^137, so a revert
// inside that margin reads as none.
function otcRootRevertsCVL(mathint exitF, mathint xR, mathint yF, mathint pR) returns bool {
    mathint e18 = exitF * 10^18;
    mathint y18 = yF * 10^18;
    mathint a18 = pR * xR;
    bool terms = e18 > max_uint256 || y18 > max_uint256 || a18 > max_uint256;
    mathint diff = e18 > a18 ? e18 - a18 : a18 - e18;
    mathint denominator = e18 + y18 + a18 + ghostSqrt[diff * diff + y18 * (y18 + 2 * e18 + 2 * a18)];
    bool late = 2 * e18 > max_uint256 || denominator > max_uint256 + 2^137;
    return pR != 0 && exitF != 0 && (terms || late);
}
