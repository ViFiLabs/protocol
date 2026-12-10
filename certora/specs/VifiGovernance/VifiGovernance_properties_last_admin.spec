// Whether the only ADMIN_ROLE grant survives every call, so the governance keeps an Admin. Own file: its own mirror.

import "setup/VifiGovernance_base.spec";
import "setup/VifiGovernance_definitions.spec";
import "setup/VifiGovernance_properties_last_admin_definitions.spec";

// --- variable_transitions ---

// GV-VT-02: when one account holds the only ADMIN_ROLE grant, no call takes it away.
// NOTE: The Admin administers its own role, so once no account holds a grant no caller can grant it again.
rule vtGvTheOnlyAdminGrantSurvivesEveryCall(env e, method f, calldataarg args, address admin)
filtered { f -> !EXCLUDED_FUNCTION_GV(f) } {
    setupVifiGovernance(e);
    require(GV_THE_ONLY_ADMIN_GRANT(admin), "SCOPE: the account holds the only ADMIN_ROLE grant");
    require(ghostGvCalledSelector == to_bytes4(f.selector), "SAFE: the call's data opens with its selector");

    f(e, args);

    uint48 since;
    uint32 currentDelay;
    uint32 pendingDelay;
    uint48 effect;
    since, currentDelay, pendingDelay, effect = getAccess(e, ADMIN_ROLE(), admin);
    assert(since != 0, "the only ADMIN_ROLE grant is still held after the call");
}

// --- reachability ---

// GV-RC-04: the account holding the only ADMIN_ROLE grant can renounce it, leaving no Admin.
rule rcGvTheOnlyAdminCanRenounceItsGrant(env e, address admin) {
    setupVifiGovernance(e);
    require(GV_THE_ONLY_ADMIN_GRANT(admin), "SCOPE: the account holds the only ADMIN_ROLE grant");
    require(e.msg.sender == admin, "SCOPE: the Admin calls for itself");

    renounceRole(e, ADMIN_ROLE(), admin);

    uint48 since;
    uint32 currentDelay;
    uint32 pendingDelay;
    uint48 effect;
    since, currentDelay, pendingDelay, effect = getAccess(e, ADMIN_ROLE(), admin);
    satisfy(since == 0, "the only Admin's renunciation leaves no ADMIN_ROLE grant");
}
