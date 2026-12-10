// VifiGovernance's canCall and isCurator as ghost answers keyed by the full question.

methods {
    // SCOPE: one governance answers every consumer, the deploy's one VifiGovernance; the answer is not keyed by it
    // SAFE: canCall never reverts (AccessManager.canCall); the delay is zero whenever the answer is immediate.
    function _.canCall(address caller, address target, bytes4 selector) external with (env e)
        => canCallVifiGovernanceCVL(e.msg.sender, caller, target, selector) expect (bool, uint32) UNRESOLVED;

    // SAFE: isCurator never reverts; it is the Curator membership alone, delay ignored (VifiGovernance.isCurator).
    // SCOPE: one governance answers; the membership is a ghost, so INV-G03's membership half is not checked here
    function _.isCurator(address account) external with (env e)
        => isCuratorVifiGovernanceCVL(e.msg.sender, account) expect bool UNRESOLVED;
}

// Whether the manager lets caller run selector on target with no delay: the immediate half of canCall. Free in
// every state, as the role table is the deploy's; no door of any scene writes it.
persistent ghost mapping(address => mapping(address => mapping(bytes4 => bool))) ghostVifiGovernanceImmediate;

// The execution delay canCall reports beside a refused answer; read only where the answer is not immediate.
persistent ghost mapping(address => mapping(address => mapping(bytes4 => uint32))) ghostVifiGovernanceDelay32;

// Whether an account holds the Curator role. Free in every state, as the role table is the deploy's.
persistent ghost mapping(address => bool) ghostVifiGovernanceIsCurator;

// How often each contract asked canCall, and isCurator.
persistent ghost mapping(address => mathint) ghostVifiGovernanceCanCallCalls {
    init_state axiom forall address asker. ghostVifiGovernanceCanCallCalls[asker] == 0;
    // SAFE: a count of calls is never negative
    axiom forall address asker. ghostVifiGovernanceCanCallCalls[asker] >= 0;
}

persistent ghost mapping(address => mathint) ghostVifiGovernanceIsCuratorCalls {
    init_state axiom forall address asker. ghostVifiGovernanceIsCuratorCalls[asker] == 0;
    // SAFE: a count of calls is never negative
    axiom forall address asker. ghostVifiGovernanceIsCuratorCalls[asker] >= 0;
}

// The question the latest canCall asked, per asking contract: the caller and the selector it named.
persistent ghost mapping(address => address) ghostVifiGovernanceLastCaller;

persistent ghost mapping(address => bytes4) ghostVifiGovernanceLastSelector;

// AccessManager answers (false, 0) to a non member and to a closed target, (delay == 0, delay) to a member and
// (executing, 0) to itself during execute, so a delay beside an immediate answer is always zero.
function canCallVifiGovernanceCVL(address asker, address caller, address target, bytes4 selector)
    returns (bool, uint32)
{
    ghostVifiGovernanceCanCallCalls[asker] = ghostVifiGovernanceCanCallCalls[asker] + 1;
    ghostVifiGovernanceLastCaller[asker] = caller;
    ghostVifiGovernanceLastSelector[asker] = selector;
    bool immediate = ghostVifiGovernanceImmediate[caller][target][selector];
    uint32 delay = immediate ? 0 : ghostVifiGovernanceDelay32[caller][target][selector];
    return (immediate, delay);
}

function isCuratorVifiGovernanceCVL(address asker, address account) returns bool {
    ghostVifiGovernanceIsCuratorCalls[asker] = ghostVifiGovernanceIsCuratorCalls[asker] + 1;
    return ghostVifiGovernanceIsCurator[account];
}

// Whether the governance door selector of target passes for caller: the gate every _onlyGovernance states, a
// target asking about itself (MetaVifi, OracleGate, VifiUSDC and VifiKeeper each ask in their _onlyGovernance).
definition VIFI_GOVERNANCE_ALLOWS(address caller, address target, bytes4 selector) returns bool =
    ghostVifiGovernanceImmediate[caller][target][selector];
