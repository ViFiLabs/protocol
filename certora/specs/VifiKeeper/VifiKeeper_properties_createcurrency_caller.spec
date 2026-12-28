// The keeper creates a currency only for a caller the governance admits. Own file: a new rule only.

import "setup/VifiKeeper_base.spec";
import "setup/VifiKeeper_solo.spec";
import "setup/VifiKeeper_properties_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// --- reverts ---

// VK-RV-07: the keeper refuses currency creation for a caller the governance does not admit now.
rule rvVkCreateCurrencyRefusesACallerTheGovernanceDoesNotAdmit(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit) {
    setupVifiKeeper(e);

    bool notAdmitted = !vkGovernanceAllows(e.msg.sender,
        sig:createCurrency(ViFiFactory.CurrencyParams, VifiKeeper.IssuerPermit).selector);

    _VifiKeeper.createCurrency@withrevert(e, p, permit);
    bool reverted = lastReverted;

    assert(notAdmitted => reverted, "a currency is created only for a caller the governance admits");
}
