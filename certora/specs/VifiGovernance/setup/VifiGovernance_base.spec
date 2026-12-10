import "../../shared/env.spec";

// The governance scene: VifiGovernance with OpenZeppelin's AccessManager as code, through its harness, and no
// neighbour. The binders' targets are free addresses, of which a binder reads only the code size.
methods {
    function ADMIN_ROLE() external returns (uint64) envfree;
    function OWNER_ROLE() external returns (uint64) envfree;
    function CURATOR_ROLE() external returns (uint64) envfree;
    function ALLOCATOR_ROLE() external returns (uint64) envfree;
    function GUARDIAN_ROLE() external returns (uint64) envfree;
    function getRoleAdmin(uint64) external returns (uint64) envfree;
    function getRoleGuardian(uint64) external returns (uint64) envfree;
    function getTargetFunctionRole(address, bytes4) external returns (uint64) envfree;
    function minSetback() external returns (uint32) envfree;
    function expiration() external returns (uint32) envfree;
    function metaVifiBound() external returns (bool) envfree;
    function keeperBound() external returns (bool) envfree;
    function vaultBound() external returns (bool) envfree;
    function deployedAdmin() external returns (address) envfree;
    function deployedOwner() external returns (address) envfree;
    function deployedCurator() external returns (address) envfree;
    function deployedAllocator() external returns (address) envfree;
    function deployedGuardian() external returns (address) envfree;
    function deployedCuratorDelay() external returns (uint32) envfree;
    function deployedGrantDelay() external returns (uint32) envfree;
    function deployedAt() external returns (uint256) envfree;
    function selMvSetVault() external returns (bytes4) envfree;
    function selMvSetFactory() external returns (bytes4) envfree;
    function selMvSetKeeper() external returns (bytes4) envfree;
    function selMvCollectManagerFee() external returns (bytes4) envfree;
    function selMvListAdapter() external returns (bytes4) envfree;
    function selMvDelistAdapter() external returns (bytes4) envfree;
    function selMvSetOtcFloors() external returns (bytes4) envfree;
    function selMvStepAdapterCap() external returns (bytes4) envfree;
    function selMvPushToHub() external returns (bytes4) envfree;
    function selMvPullFromHub() external returns (bytes4) envfree;
    function selMvDeployIdle() external returns (bytes4) envfree;
    function selMvDeployHubToHeadroom() external returns (bytes4) envfree;
    function selMvSetOtcPremiumLimit() external returns (bytes4) envfree;
    function selMvPause() external returns (bytes4) envfree;
    function selMvCosignTermination() external returns (bytes4) envfree;
    function selVkCreateCurrency() external returns (bytes4) envfree;
    function selVkAddDepth() external returns (bytes4) envfree;
    function selVkRemoveDepth() external returns (bytes4) envfree;
    function selVuSetFees() external returns (bytes4) envfree;
    function selVuSetEpochTiming() external returns (bytes4) envfree;

    // SAFE: consumeScheduledOp asks its caller this view, a STATICCALL that writes nothing; any bytes4 it answers
    function _.isConsumingScheduledOp() external => NONDET;
}

// SCOPE: execute, multicall and updateAuthority call out to no callee the scene knows; parametric rules leave them out
definition EXCLUDED_FUNCTION_GV(method f) returns bool =
    f.selector == sig:execute(address,bytes).selector
    || f.selector == sig:multicall(bytes[]).selector
    || f.selector == sig:updateAuthority(address,address).selector
    ;

function setupBoundariesVifiGovernance() {
}

function setupVifiGovernance(env e) {
    setupEnv(e);
    setupBoundariesVifiGovernance();
    require(e.msg.value == 0, "SCOPE: the methods the rules call are not payable");
}
