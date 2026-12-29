// The helpers of the governance properties spec, which imports this file.

// SCOPE: a check at deployment steps over one view, so the constructor's base case is its claim
definition DEPLOYMENT_ONLY_GV(method f) returns bool = f.selector == sig:expiration().selector;

// The five roles a deployment appoints.
definition DEPLOYED_ROLE_GV(uint64 role) returns bool =
    role == ADMIN_ROLE() || role == OWNER_ROLE() || role == CURATOR_ROLE() || role == ALLOCATOR_ROLE()
    || role == GUARDIAN_ROLE()
    ;

// The seven days that bound the execution window, in seconds.
definition MAX_EXECUTION_WINDOW_GV() returns mathint = 7 * 24 * 3600;

// The role ids as the code declares them, for a quantified body, which cannot call the getters: AccessManager's
// ADMIN_ROLE and VifiGovernance's four constants.
definition ADMIN_ROLE_ID_GV() returns uint64 = 0;
definition CURATOR_ROLE_ID_GV() returns uint64 = 1;
definition ALLOCATOR_ROLE_ID_GV() returns uint64 = 2;
definition GUARDIAN_ROLE_ID_GV() returns uint64 = 3;
definition OWNER_ROLE_ID_GV() returns uint64 = 4;

// The five roles a deployment appoints, by their ids.
definition DEPLOYED_ROLE_ID_GV(uint64 role) returns bool =
    role == ADMIN_ROLE_ID_GV() || role == OWNER_ROLE_ID_GV() || role == CURATOR_ROLE_ID_GV()
    || role == ALLOCATOR_ROLE_ID_GV() || role == GUARDIAN_ROLE_ID_GV();

// AccessManager's minSetback, five days: VifiGovernance does not override it.
definition MIN_SETBACK_GV() returns mathint = 5 * 24 * 3600;

// The value a packed Time.Delay answers at a time point, as its get: the new value once its effect is due, else
// the old one. The packing: effect << 64 | valueBefore << 32 | valueAfter.
definition DELAY_AT_GV(uint112 packed, mathint timepoint) returns mathint =
    to_mathint(packed) / 2 ^ 64 <= timepoint ? to_mathint(packed) % 2 ^ 32 : (to_mathint(packed) / 2 ^ 32) % 2 ^ 32;

// SAFE: the mirror of each member's packed execution delay and each role's packed grant delay, as the manager stores
// them, zero before the constructor.
persistent ghost mapping(uint64 => mapping(address => uint112)) ghostGvMemberDelay {
    init_state axiom forall uint64 role. forall address account. ghostGvMemberDelay[role][account] == 0;
}
persistent ghost mapping(uint64 => uint112) ghostGvGrantDelay {
    init_state axiom forall uint64 role. ghostGvGrantDelay[role] == 0;
}

hook Sload Time.Delay delay _roles[KEY uint64 role].members[KEY address account].delay {
    require(ghostGvMemberDelay[role][account] == delay, "SAFE: binds a member's delay read to its mirror");
}

hook Sstore _roles[KEY uint64 role].members[KEY address account].delay Time.Delay newDelay {
    ghostGvMemberDelay[role][account] = newDelay;
}

hook Sload Time.Delay delay _roles[KEY uint64 role].grantDelay {
    require(ghostGvGrantDelay[role] == delay, "SAFE: binds a role's grant delay read to its mirror");
}

hook Sstore _roles[KEY uint64 role].grantDelay Time.Delay newDelay {
    ghostGvGrantDelay[role] = newDelay;
}

// SAFE: the mirror of the deployment's inputs the harness records: the Curator's appointee, its execution delay,
// the grant delay and the deployment's time.
persistent ghost address ghostGvDeployedCurator;
persistent ghost uint32 ghostGvDeployedCuratorDelay;
persistent ghost uint32 ghostGvDeployedGrantDelay;
persistent ghost uint256 ghostGvDeployedAt;

hook Sload address curator currentContract.deployedAppointment.curator {
    require(ghostGvDeployedCurator == curator, "SAFE: binds the recorded Curator's read to its mirror");
}

hook Sstore currentContract.deployedAppointment.curator address newCurator {
    ghostGvDeployedCurator = newCurator;
}

hook Sload uint32 delay currentContract.deployedDelays.curator {
    require(ghostGvDeployedCuratorDelay == delay, "SAFE: binds the recorded Curator delay's read to its mirror");
}

hook Sstore currentContract.deployedDelays.curator uint32 newDelay {
    ghostGvDeployedCuratorDelay = newDelay;
}

hook Sload uint32 delay currentContract.deployedDelays.grant {
    require(ghostGvDeployedGrantDelay == delay, "SAFE: binds the recorded grant delay's read to its mirror");
}

hook Sstore currentContract.deployedDelays.grant uint32 newDelay {
    ghostGvDeployedGrantDelay = newDelay;
}

hook Sload uint256 time deployedTime {
    require(ghostGvDeployedAt == time, "SAFE: binds the recorded deployment time's read to its mirror");
}

hook Sstore deployedTime uint256 newTime {
    ghostGvDeployedAt = newTime;
}

// TRUSTED: a member's delay is one a grant writes: a change still pending is a cut, written at or before the block time
function requireGvDelayWritten(env e, uint64 role, address account) {
    uint48 since;
    uint32 current;
    uint32 pending;
    uint48 effect;
    since, current, pending, effect = getAccess(e, role, account);
    require(effect == 0 || (pending < current && to_mathint(effect) >= current - pending
        && to_mathint(effect) - (current - pending) <= to_mathint(e.block.timestamp)),
        "TRUSTED: a pending delay is a cut written by now");
}

// SAFE: the mirror of each operation's schedule, its time point and its nonce, as the manager stores them.
ghost mapping(bytes32 => uint48) ghostGvScheduleTimepoint;
ghost mapping(bytes32 => uint32) ghostGvScheduleNonce;

hook Sload uint48 timepoint _schedules[KEY bytes32 id].timepoint {
    require(ghostGvScheduleTimepoint[id] == timepoint, "SAFE: binds a schedule's time read to its mirror");
}

hook Sstore _schedules[KEY bytes32 id].timepoint uint48 newTimepoint {
    ghostGvScheduleTimepoint[id] = newTimepoint;
}

hook Sload uint32 nonce _schedules[KEY bytes32 id].nonce {
    require(ghostGvScheduleNonce[id] == nonce, "SAFE: binds a schedule's nonce read to its mirror");
}

hook Sstore _schedules[KEY bytes32 id].nonce uint32 newNonce {
    ghostGvScheduleNonce[id] = newNonce;
}

// TRUSTED: every set schedule sits over the nonce its scheduling raised, whichever operation a call consumes
function requireGvSchedulesWritten() {
    require(forall bytes32 id. ghostGvScheduleTimepoint[id] == 0 || ghostGvScheduleNonce[id] != 0,
        "TRUSTED: every set schedule sits over a nonce above zero");
}

// The words a binder's call reads: the caller's delay in the binder's role and every operation's schedule.
function setupGvBinderCall(env e, bytes4 binder, address target) {
    uint64 role = getTargetFunctionRole(currentContract, binder);
    requireGvDelayWritten(e, role, e.msg.sender);
    requireGvSchedulesWritten();
}
