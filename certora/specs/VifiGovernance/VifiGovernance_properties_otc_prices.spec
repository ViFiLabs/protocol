// Binding the core maps its nineteen functions, OTC prices included, to their roles. Own file: its own selector table.

import "setup/VifiGovernance_base.spec";
import "setup/VifiGovernance_definitions.spec";

// The core binder's table on the fixed code: the OTC door prices in the Allocator's fifth slot, where the premium
// limit stood before the fix deprecated it, the theta floor's setter in the Curator's fifth slot, and the forced
// delisting, the recovery of a retired venue and the fee split in the Curator's sixth to eighth slots.

methods {
    function selMvSetOtcPrices() external returns (bytes4) envfree;
    function selMvSetThetaMin() external returns (bytes4) envfree;
    function selMvForceDelistAdapter() external returns (bytes4) envfree;
    function selMvRecoverRetiredVenue() external returns (bytes4) envfree;
    function selMvSetAlphaBps() external returns (bytes4) envfree;
}

// --- high_level ---

// GV-HL-01a: binding the fixed protocol sets its flag.
rule hlGvTheCoresFixedBinderSetsItsFlag(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindMetaVifi(address).selector), target);

    bindMetaVifi(e, target);

    assert(metaVifiBound(), "the core's binder sets its flag");
}

// GV-HL-01b: binding the fixed protocol maps each of its nineteen functions to its role.
rule hlGvTheCoresFixedBinderMapsItsTable(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindMetaVifi(address).selector), target);

    bindMetaVifi(e, target);

    assert(getTargetFunctionRole(target, selMvSetVault()) == ADMIN_ROLE()
        && getTargetFunctionRole(target, selMvSetFactory()) == ADMIN_ROLE()
        && getTargetFunctionRole(target, selMvSetKeeper()) == ADMIN_ROLE(),
        "the pointer setters are the Admin's");
    assert(getTargetFunctionRole(target, selMvCollectManagerFee()) == OWNER_ROLE(),
        "the manager fee collection is the Owner's");
    assert(getTargetFunctionRole(target, selMvListAdapter()) == CURATOR_ROLE()
        && getTargetFunctionRole(target, selMvDelistAdapter()) == CURATOR_ROLE()
        && getTargetFunctionRole(target, selMvSetOtcFloors()) == CURATOR_ROLE()
        && getTargetFunctionRole(target, selMvStepAdapterCap()) == CURATOR_ROLE(),
        "listing, delisting, cap steps and OTC floors are the Curator's");
    assert(getTargetFunctionRole(target, selMvSetThetaMin()) == CURATOR_ROLE(), "the theta floor is the Curator's");
    assert(getTargetFunctionRole(target, selMvForceDelistAdapter()) == CURATOR_ROLE()
        && getTargetFunctionRole(target, selMvRecoverRetiredVenue()) == CURATOR_ROLE()
        && getTargetFunctionRole(target, selMvSetAlphaBps()) == CURATOR_ROLE(),
        "the forced delisting, a retired venue's recovery and the fee split are the Curator's");
    assert(getTargetFunctionRole(target, selMvPushToHub()) == ALLOCATOR_ROLE()
        && getTargetFunctionRole(target, selMvPullFromHub()) == ALLOCATOR_ROLE()
        && getTargetFunctionRole(target, selMvDeployIdle()) == ALLOCATOR_ROLE()
        && getTargetFunctionRole(target, selMvDeployHubToHeadroom()) == ALLOCATOR_ROLE()
        && getTargetFunctionRole(target, selMvSetOtcPrices()) == ALLOCATOR_ROLE(),
        "the hub, idle, defend and OTC door price doors are the Allocator's");
    assert(getTargetFunctionRole(target, selMvPause()) == GUARDIAN_ROLE()
        && getTargetFunctionRole(target, selMvCosignTermination()) == GUARDIAN_ROLE(),
        "pause and co-sign are the Guardian's");
}
