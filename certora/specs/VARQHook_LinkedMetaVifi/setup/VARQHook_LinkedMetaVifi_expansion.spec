// The expansion lane: every rule importing this layer swaps USDC in, so the hook never calls the core's contraction;
// the door is answered by a body that fails the rule if a path reaches it, which keeps the cut exact and checked.

import "VARQHook_LinkedMetaVifi_swap.spec";

methods {
    // SCOPE: this lane swaps USDC in, so no kept path calls the contraction door; the contraction lane runs it as code
    function _MetaVifi.contraction(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => qmOtherDoorCVL();
}

function qmOtherDoorCVL() returns (uint256, uint256) {
    assert(false, "a swap of this lane reaches only its own door");
    uint256 amountIn;
    uint256 amountOut;
    return (amountIn, amountOut);
}
