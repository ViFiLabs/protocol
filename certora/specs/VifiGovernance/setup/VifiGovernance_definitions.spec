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
