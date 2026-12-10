// Entry file for the only Admin's grant across every call, ADMIN_ROLE administered by itself. Own file: that premise.

import "VifiGovernance_properties_last_admin.spec";

// The governance setup word for word, then ADMIN_ROLE's admin as AccessManager keeps it, so a counterexample does
// not start from another role administering the Admin.
override function setupVifiGovernance(env e) {
    setupEnv(e);
    setupBoundariesVifiGovernance();
    require(e.msg.value == 0, "SCOPE: the methods the rules call are not payable");
    require(getRoleAdmin(ADMIN_ROLE()) == ADMIN_ROLE(),
        "SAFE: _setRoleAdmin refuses ADMIN_ROLE, so its admin keeps the zero it starts with, its own id");
}

// NOTE: The rule as written, over the setup above.
use rule vtGvTheOnlyAdminGrantSurvivesEveryCall;
