// The fix's depth fee floor read on the core's own answer, for the runners that re-read or restate the fee change:
// the core's depthNavCapBps is a pure view that returns its compiled cap.

// The core's depth NAV cap in basis points, the constant its pure view returns (the vault's base setup answers the
// view with the same 10).
persistent ghost uint256 ghostVuDfDepthNavCapBps {
    // SAFE: the axiom restates DEPTH_NAV_CAP_BPS of IDepth.sol, 10, which MetaVifi.depthNavCapBps returns
    axiom ghostVuDfDepthNavCapBps == 10;
}

// The vault's entry plus exit fee floor in basis points, five times the core's cap (DEPTH_FEE_FLOOR_MULTIPLE).
definition VU_DF_FEE_FLOOR_BPS() returns mathint = ghostVuDfDepthNavCapBps * 5;

// The floor each of the entry and exit fees must reach alone, half the floor rounded up (DEPTH_FEE_FLOOR_LEGS, 2;
// VifiUSDC.setFees).
definition VU_DF_LEG_FEE_FLOOR_BPS() returns mathint = (VU_DF_FEE_FLOOR_BPS() + 1) / 2;
