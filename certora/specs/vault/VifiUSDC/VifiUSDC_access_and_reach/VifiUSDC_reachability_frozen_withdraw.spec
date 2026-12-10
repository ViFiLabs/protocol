// While an unresponsive venue is frozen, a user can still withdraw from their funded share. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reachability_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- reachability ---

// VU-RC-26: while an unresponsive venue is frozen, a user can still withdraw from their funded share.
rule rcVuAControllerCanWithdrawWhileAVenueIsFrozen(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);
    require(ghostMvCvlAycFrozenHeld256 > 0, "SCOPE: the witness runs while a silent venue is frozen");

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    mathint paidOutBefore = ghostVuEpochDelivered256[head];

    withdraw(e, assets, receiver, controller);

    satisfy(ghostVuEpochDelivered256[head] > paidOutBefore, "the freeze leaves a priced epoch's withdrawal open");
}
