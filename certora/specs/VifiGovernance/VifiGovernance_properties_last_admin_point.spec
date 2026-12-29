// The only Admin gives its role up after a real genesis. Own file: its first rule is expected to fail.

import "setup/VifiGovernance_last_admin_point_definitions.spec";

// --- variable_transitions ---

// GV-VT-02b: after one genesis, renouncing does not take the only Admin's ADMIN_ROLE grant away.
// UNSAFE: one genesis and one call, the only Admin's own renouncing; we lose other starts
rule vtGvTheOnlyAdminGrantSurvivesItsRenouncingFromOneStart(env eGenesis, env eLater, address deployer,
    address admin) {
    setupGvAdminSeatHandedOver(eGenesis, eLater, deployer, admin);
    bool onlyGrant = ghostGvAdminSince[admin] != 0 && ghostGvAdminSince[deployer] == 0;

    renounceRole(eLater, ADMIN_ROLE(), admin);

    uint48 since;
    uint32 currentDelay;
    uint32 pendingDelay;
    uint48 effect;
    since, currentDelay, pendingDelay, effect = getAccess(eLater, ADMIN_ROLE(), admin);
    assert(onlyGrant => since != 0, "the only ADMIN_ROLE grant is still held after the call");
}

// --- reachability ---

// GV-RC-05: the only Admin can renounce its role and is then refused a new grant.
// UNSAFE: one genesis and one call, the only Admin's own renouncing; we lose other starts
rule rcGvTheOnlyAdminCanRenounceAndIsThenRefusedANewGrant(env eGenesis, env eLater, address deployer,
    address admin) {
    setupGvAdminSeatHandedOver(eGenesis, eLater, deployer, admin);
    bool onlyGrant = ghostGvAdminSince[admin] != 0 && ghostGvAdminSince[deployer] == 0;

    renounceRole(eLater, ADMIN_ROLE(), admin);
    bool noGrantLeft = ghostGvAdminSince[admin] == 0 && ghostGvAdminSince[deployer] == 0;

    ghostGvCalledSelector = to_bytes4(sig:grantRole(uint64,address,uint32).selector);
    grantRole@withrevert(eLater, ADMIN_ROLE(), admin, 0);
    bool refused = lastReverted;

    satisfy(onlyGrant && noGrantLeft && refused,
        "the only Admin renounces, no account holds the role, and its new grant is refused");
}
