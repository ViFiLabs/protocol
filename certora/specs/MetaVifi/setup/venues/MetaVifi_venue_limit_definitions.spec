// The contract alias and the venue limit of the listing limit rules, with no cap on the list's length.

import "../core/MetaVifi_one_call_cuts.spec";

// Own scene: the core's shared scene cuts the list at two venues, so a listing there never meets the limit.
// UNSAFE: optimistic loop_iter 5 drops a registry past five venues where a listing walks the list.
using MetaVifiHarness as _MetaVifi;

methods {
    function _MetaVifi.adapterCount() external returns (uint256) envfree;

    // PROVER: both rules call listAdapter alone, so these calls and the reads that walk the venues leave the scene
    function _MetaVifi.claimFiat(bytes32, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.writeDown(address, uint256, bytes32) external => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256) => NONDET DELETE;
    function _MetaVifi.nav() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.navL() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.navLP(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.maxDraw() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.deployableFloat() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.pendingGain() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.aycStatus() external returns (uint256, address[], uint256) => NONDET DELETE;
    function _MetaVifi.terminationPending() external returns (bool) => NONDET DELETE;
    function _MetaVifi.residualDepth(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.impairmentResidual() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.liquidCapacity(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.liquidCapacityTotal() external returns (uint256) => NONDET DELETE;
}

// SAFE: retyped file level AYC_MAX_VENUES of AycLib, with no getter.
definition AYC_VENUE_LIMIT_MV_CVL() returns mathint = 4;
