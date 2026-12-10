// The methods entries and the overflow bound of the exit roots' agreement spec, which imports this file.

import "../../../shared/math.spec";

methods {
    function optimalR(uint256, uint256, uint256, uint256) external returns (uint256) envfree;
    function tryOptimalR(uint256, uint256, uint256, uint256) external returns (bool, uint256) envfree;
}

// The WAD both roots scale by.
definition EXIT_ROOT_WAD() returns mathint = 1000000000000000000;

// Whether the two roots' shared root can overflow: past a zero rate and a zero exit, _root's three terms at 1e18 scale
// (exitF * 1e18, yF * 1e18, pR * xR), twice the scaled exit, or the denominator scaled back past 256 bits. The shifted
// denominator rounds each term and its square root up, so scaled back it is above the unshifted one by less than
// 2^200 (the shift is at most 136 and each shifted term is under 2^120): this counts the last source from
// 2^256 - 2^200 on, so an input it counts as clear surely overflows nowhere.
function exitRootsOverflow(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) returns bool {
    mathint e18 = exitF * EXIT_ROOT_WAD();
    mathint y18 = yF * EXIT_ROOT_WAD();
    mathint a18 = pR * xR;
    bool terms = e18 > max_uint256 || y18 > max_uint256 || a18 > max_uint256;
    mathint diff = e18 > a18 ? e18 - a18 : a18 - e18;
    mathint denominator = e18 + y18 + a18 + ghostSqrt[diff * diff + y18 * (y18 + 2 * e18 + 2 * a18)];
    bool late = 2 * e18 > max_uint256 || denominator + 2^200 > max_uint256;
    return pR != 0 && exitF != 0 && (terms || late);
}
