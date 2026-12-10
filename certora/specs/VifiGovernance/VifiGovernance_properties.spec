// Roles and delays at deployment, the execution window, and binding the core, keeper and vault once. Own file: the governance harness.

import "setup/VifiGovernance_base.spec";
import "setup/VifiGovernance_definitions.spec";

// --- valid_state ---

// GV-VS-01: at deployment the Admin heads the Owner and the Guardian, the Owner the Curator and the Allocator.
invariant vsGvTheDeployedRoleTree()
    getRoleAdmin(OWNER_ROLE()) == ADMIN_ROLE() && getRoleAdmin(GUARDIAN_ROLE()) == ADMIN_ROLE()
    && getRoleAdmin(CURATOR_ROLE()) == OWNER_ROLE() && getRoleAdmin(ALLOCATOR_ROLE()) == OWNER_ROLE()
filtered { f -> DEPLOYMENT_ONLY_GV(f) }
{ preserved constructor() with (env eC) { setupVifiGovernance(eC); } }

// GV-VS-02: at deployment the Guardian guards the Curator's and the Allocator's operations, the Admin the rest.
invariant vsGvTheDeployedGuardians()
    getRoleGuardian(CURATOR_ROLE()) == GUARDIAN_ROLE() && getRoleGuardian(ALLOCATOR_ROLE()) == GUARDIAN_ROLE()
    && getRoleGuardian(ADMIN_ROLE()) == ADMIN_ROLE() && getRoleGuardian(OWNER_ROLE()) == ADMIN_ROLE()
    && getRoleGuardian(GUARDIAN_ROLE()) == ADMIN_ROLE()
filtered { f -> DEPLOYMENT_ONLY_GV(f) }
{ preserved constructor() with (env eC) { setupVifiGovernance(eC); } }

// GV-VS-03: at deployment only the Curator's appointee carries an execution delay, the one configured.
invariant vsGvOnlyTheCuratorCarriesAnExecutionDelay(env e, uint64 role, address account)
    to_mathint(executionDelayOf(e, role, account))
        == ((role == CURATOR_ROLE() && account == deployedCurator()) ? to_mathint(deployedCuratorDelay()) : 0)
filtered { f -> DEPLOYMENT_ONLY_GV(f) }
{ preserved constructor() with (env eC) { setupVifiGovernance(eC); } }

// GV-VS-04: at deployment the five roles share the configured grant delay, in force once the setback passes.
invariant vsGvTheRolesShareTheGrantDelayAfterTheSetback(env e, uint64 role)
    DEPLOYED_ROLE_GV(role) => to_mathint(getRoleGrantDelay(e, role))
        == (e.block.timestamp >= deployedAt() + minSetback() ? to_mathint(deployedGrantDelay()) : 0)
filtered { f -> DEPLOYMENT_ONLY_GV(f) }
{ preserved constructor() with (env eC) { setupVifiGovernance(eC); } }

// GV-VS-05: at deployment the zero address holds none of the four roles below the Admin.
invariant vsGvNoRoleBelowTheAdminGoesToTheZeroAddress(env e)
    memberSince(e, OWNER_ROLE(), 0) == 0 && memberSince(e, CURATOR_ROLE(), 0) == 0
    && memberSince(e, ALLOCATOR_ROLE(), 0) == 0 && memberSince(e, GUARDIAN_ROLE(), 0) == 0
filtered { f -> DEPLOYMENT_ONLY_GV(f) }
{ preserved constructor() with (env eC) { setupVifiGovernance(eC); } }

// GV-VS-06: the execution window is above zero and at most seven days.
invariant vsGvTheExecutionWindowIsAboveZeroAndAtMostSevenDays()
    expiration() > 0 && to_mathint(expiration()) <= MAX_EXECUTION_WINDOW_GV()
filtered { f -> !EXCLUDED_FUNCTION_GV(f) }
{ preserved constructor() with (env eC) { setupVifiGovernance(eC); } }

// --- variable_transitions ---

// GV-VT-01: a bound flag is raised only by its own binding, and no call lowers it.
rule vtGvABoundFlagRisesOnlyInItsBinderAndNeverFalls(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_GV(f) } {
    setupVifiGovernance(e);

    bool metaBefore = metaVifiBound();
    bool keeperBefore = keeperBound();
    bool vaultBefore = vaultBound();

    f(e, args);

    assert((metaBefore => metaVifiBound()) && (keeperBefore => keeperBound()) && (vaultBefore => vaultBound()),
        "no call lowers a bound flag");
    assert(!metaBefore && metaVifiBound() => f.selector == sig:bindMetaVifi(address).selector,
        "the core's flag rises only in its binder");
    assert(!keeperBefore && keeperBound() => f.selector == sig:bindKeeper(address).selector,
        "the keeper's flag rises only in its binder");
    assert(!vaultBefore && vaultBound() => f.selector == sig:bindVault(address).selector,
        "the vault's flag rises only in its binder");
}

// --- unit_tests ---

// GV-UT-01: binding the protocol sets its flag and maps each of its fifteen functions to its role.
rule utGvTheCoresBinderWritesItsTable(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindMetaVifi(address).selector), target);

    bindMetaVifi(e, target);

    assert(metaVifiBound(), "the core's binder sets its flag");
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
    assert(getTargetFunctionRole(target, selMvPushToHub()) == ALLOCATOR_ROLE()
        && getTargetFunctionRole(target, selMvPullFromHub()) == ALLOCATOR_ROLE()
        && getTargetFunctionRole(target, selMvDeployIdle()) == ALLOCATOR_ROLE()
        && getTargetFunctionRole(target, selMvDeployHubToHeadroom()) == ALLOCATOR_ROLE()
        && getTargetFunctionRole(target, selMvSetOtcPremiumLimit()) == ALLOCATOR_ROLE(),
        "the hub, idle, defend and premium limit doors are the Allocator's");
    assert(getTargetFunctionRole(target, selMvPause()) == GUARDIAN_ROLE()
        && getTargetFunctionRole(target, selMvCosignTermination()) == GUARDIAN_ROLE(),
        "pause and co-sign are the Guardian's");
}

// GV-UT-02: binding the keeper sets its flag and maps creation and depth moves to their roles.
rule utGvTheKeepersBinderWritesItsTable(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindKeeper(address).selector), target);

    bindKeeper(e, target);

    assert(keeperBound(), "the keeper's binder sets its flag");
    assert(getTargetFunctionRole(target, selVkCreateCurrency()) == CURATOR_ROLE(),
        "currency creation is the Curator's");
    assert(getTargetFunctionRole(target, selVkAddDepth()) == ALLOCATOR_ROLE()
        && getTargetFunctionRole(target, selVkRemoveDepth()) == ALLOCATOR_ROLE(),
        "depth moves are the Allocator's");
}

// GV-UT-03: binding the vault sets its flag and maps its fee and epoch settings to their roles.
rule utGvTheVaultsBinderWritesItsTable(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindVault(address).selector), target);

    bindVault(e, target);

    assert(vaultBound(), "the vault's binder sets its flag");
    assert(getTargetFunctionRole(target, selVuSetFees()) == OWNER_ROLE(), "the vault's fees are the Owner's");
    assert(getTargetFunctionRole(target, selVuSetEpochTiming()) == CURATOR_ROLE(), "epoch timing is the Curator's");
}

// GV-UT-04: the Curator check answers whether the account holds the Curator role, and nothing else.
rule utGvIsCuratorAnswersCuratorMembership(env e, address account) {
    setupVifiGovernance(e);
    requireGvDelayWritten(e, CURATOR_ROLE(), account);

    bool member;
    uint32 delay;
    member, delay = hasRole(e, CURATOR_ROLE(), account);

    assert(isCurator(e, account) == member, "isCurator answers Curator membership");
}

// GV-UT-05: once the protocol is bound, an account outside a role can neither call nor schedule its functions.
rule utGvAnAccountOutsideARoleCannotCallItsDoors(env e, env eCall, address target, address account) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindMetaVifi(address).selector), target);

    bindMetaVifi(e, target);

    require(account != currentContract, "SCOPE: an account, not the manager relaying a call");
    requireGvDelayWritten(eCall, OWNER_ROLE(), account);
    requireGvDelayWritten(eCall, CURATOR_ROLE(), account);
    requireGvDelayWritten(eCall, ALLOCATOR_ROLE(), account);
    requireGvDelayWritten(eCall, GUARDIAN_ROLE(), account);

    bool owner;
    uint32 ownerDelay;
    owner, ownerDelay = hasRole(eCall, OWNER_ROLE(), account);
    bool curator;
    uint32 curatorDelay;
    curator, curatorDelay = hasRole(eCall, CURATOR_ROLE(), account);
    bool allocator;
    uint32 allocatorDelay;
    allocator, allocatorDelay = hasRole(eCall, ALLOCATOR_ROLE(), account);
    bool guardian;
    uint32 guardianDelay;
    guardian, guardianDelay = hasRole(eCall, GUARDIAN_ROLE(), account);

    bool collectNow;
    uint32 collectDelay;
    collectNow, collectDelay = canCall(eCall, account, target, selMvCollectManagerFee());
    bool listNow;
    uint32 listDelay;
    listNow, listDelay = canCall(eCall, account, target, selMvListAdapter());
    bool pushNow;
    uint32 pushDelay;
    pushNow, pushDelay = canCall(eCall, account, target, selMvPushToHub());
    bool pauseNow;
    uint32 pauseDelay;
    pauseNow, pauseDelay = canCall(eCall, account, target, selMvPause());

    assert(!owner => !collectNow && collectDelay == 0, "outside the Owner role, the fee collection is closed");
    assert(!curator => !listNow && listDelay == 0, "outside the Curator role, listAdapter is closed");
    assert(!allocator => !pushNow && pushDelay == 0, "outside the Allocator role, pushToHub is closed");
    assert(!guardian => !pauseNow && pauseDelay == 0, "outside the Guardian role, pause is closed");
}

// --- reverts ---

// GV-RV-01: once the protocol is bound, binding it again fails.
rule rvGvTheCoresBinderRunsOnce(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindMetaVifi(address).selector), target);

    require(metaVifiBound(), "SCOPE: the core's binder has run");

    bindMetaVifi@withrevert(e, target);

    assert(lastReverted, "a second run of the core's binder reverts");
}

// GV-RV-02: once the keeper is bound, binding it again fails.
rule rvGvTheKeepersBinderRunsOnce(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindKeeper(address).selector), target);

    require(keeperBound(), "SCOPE: the keeper's binder has run");

    bindKeeper@withrevert(e, target);

    assert(lastReverted, "a second run of the keeper's binder reverts");
}

// GV-RV-03: once the vault is bound, binding it again fails.
rule rvGvTheVaultsBinderRunsOnce(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindVault(address).selector), target);

    require(vaultBound(), "SCOPE: the vault's binder has run");

    bindVault@withrevert(e, target);

    assert(lastReverted, "a second run of the vault's binder reverts");
}

// --- reachability ---

// GV-RC-01: the protocol can be bound.
rule rcGvTheCoresBinderRuns(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindMetaVifi(address).selector), target);

    bindMetaVifi(e, target);

    satisfy(metaVifiBound(), "the core's binder runs");
}

// GV-RC-02: the keeper can be bound.
rule rcGvTheKeepersBinderRuns(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindKeeper(address).selector), target);

    bindKeeper(e, target);

    satisfy(keeperBound(), "the keeper's binder runs");
}

// GV-RC-03: the vault can be bound.
rule rcGvTheVaultsBinderRuns(env e, address target) {
    setupVifiGovernance(e);
    setupGvBinderCall(e, to_bytes4(sig:bindVault(address).selector), target);

    bindVault(e, target);

    satisfy(vaultBound(), "the vault's binder runs");
}
