// The end of genesis, where the deploy key hands ADMIN_ROLE to the Admin, for the spec that imports this file.

import "VifiGovernance_base.spec";
import "VifiGovernance_definitions.spec";
import "VifiGovernance_properties_last_admin_definitions.spec";

// The time of the genesis block and of the Admin's call one day later.
definition GV_POINT_GENESIS() returns mathint = 1794873600;
definition GV_POINT_LATER() returns mathint = GV_POINT_GENESIS() + 86400;

// The governance as its constructor leaves it when the deploy script seats its own key in every role.
function setupGvDeployKeySeated(env e, address deployer) {
    setupVifiGovernance(e);
    require(to_mathint(e.block.timestamp) == GV_POINT_GENESIS() && e.msg.sender == deployer,
        "SCOPE: the deploy key sends the hand-over in the block of genesis");
    uint48 since;
    uint32 currentDelay;
    uint32 pendingDelay;
    uint48 effect;
    since, currentDelay, pendingDelay, effect = getAccess(e, ADMIN_ROLE(), deployer);
    require(to_mathint(since) == GV_POINT_GENESIS() && currentDelay == 0 && pendingDelay == 0 && effect == 0,
        "SCOPE: the constructor's grant to the deploy key, at once and with no execution delay");
    require(GV_THE_ONLY_ADMIN_GRANT(deployer), "SCOPE: the constructor makes no other ADMIN_ROLE grant");
    require(getRoleAdmin(ADMIN_ROLE()) == ADMIN_ROLE(),
        "SAFE: _setRoleAdmin refuses ADMIN_ROLE, so its admin keeps the zero it starts with, its own id");
    require(getRoleGrantDelay(e, ADMIN_ROLE()) == 0, "SCOPE: genesis sets every grant delay to zero");
    // The two reads above bind both stored words to their mirrors.
    require(ghostGvMemberDelay[GV_ADMIN_ROLE_ID()][deployer] == 0,
        "SCOPE: the constructor stores the deploy key's delay as a plain zero, with no time of a change");
    require(to_mathint(ghostGvGrantDelay[GV_ADMIN_ROLE_ID()]) == (GV_POINT_GENESIS() + MIN_SETBACK_GV()) * 2 ^ 64,
        "SCOPE: the constructor stores zero as the grant delay now and next, the next due five days after genesis");
}

// The two real calls that end genesis: the grant to the Admin, then the deploy key's own removal.
function handGvAdminSeatOver(env e, address deployer, address admin) {
    require(admin != 0 && admin != deployer && admin != currentContract,
        "SCOPE: the deploy script refuses an Admin at zero or at the deploy key, and names an account of its own");
    ghostGvCalledSelector = to_bytes4(sig:grantRole(uint64,address,uint32).selector);
    grantRole(e, ADMIN_ROLE(), admin, 0);
    ghostGvCalledSelector = to_bytes4(sig:revokeRole(uint64,address).selector);
    revokeRole(e, ADMIN_ROLE(), deployer);
}

// The whole start, and the Admin's own block a day later.
function setupGvAdminSeatHandedOver(env eGenesis, env eLater, address deployer, address admin) {
    setupGvDeployKeySeated(eGenesis, deployer);
    handGvAdminSeatOver(eGenesis, deployer, admin);
    setupVifiGovernance(eLater);
    require(to_mathint(eLater.block.timestamp) == GV_POINT_LATER() && eLater.msg.sender == admin,
        "SCOPE: the Admin calls one day after genesis");
}
