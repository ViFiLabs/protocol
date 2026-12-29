// The contraction lane: every rule importing this layer swaps FT in, so the hook never calls the core's expansion;
// the door is answered by a body that fails the rule if a path reaches it, which keeps the cut exact and checked.

import "VARQHook_LinkedMetaVifi_swap.spec";

methods {
    // SCOPE: this lane swaps FT in, so no kept path calls the expansion door; the expansion lane runs it as code
    function _MetaVifi.expansion(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => qmOtherDoorCVL();
}

function qmOtherDoorCVL() returns (uint256, uint256) {
    assert(false, "a swap of this lane reaches only its own door");
    uint256 amountIn;
    uint256 amountOut;
    return (amountIn, amountOut);
}
