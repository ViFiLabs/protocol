// Below the overflow bound, the reverting exit root can refuse an input and size an exit above zero. Own file: its own exit roots harness.

import "../setup/math/MetaVifi_exitmath_root_agreement_definitions.spec";

// ExitMath's two exit roots, the reverting one the core inlines and the one the desk's band reads, over the shared
// mulDiv and square-root models: what each does where their arithmetic overflows, and below that bound.

// --- reachability ---

// MV-RC-219: below the overflow bound, the reverting exit root can refuse an input.
// NOTE: The code has no root test left: below the bound, the only refusal is a zero rate (ExitMath.optimalR's
// ZeroRate).
rule rcMvTheRevertingExitRootCanRefuseBelowTheBound(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    bool over = exitRootsOverflow(exitF, xR, yF, pR);
    optimalR@withrevert(exitF, xR, yF, pR);
    bool refused = lastReverted;
    satisfy(!over && refused, "the reverting root reverts on an input that overflows nowhere");
}

// MV-RC-220: below the overflow bound, the reverting exit root can size an exit above zero.
rule rcMvTheRevertingExitRootCanSizeAnExitBelowTheBound(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    bool over = exitRootsOverflow(exitF, xR, yF, pR);
    uint256 root = optimalR(exitF, xR, yF, pR);
    satisfy(!over && root > 0, "a root above zero comes back from an input that overflows nowhere");
}
