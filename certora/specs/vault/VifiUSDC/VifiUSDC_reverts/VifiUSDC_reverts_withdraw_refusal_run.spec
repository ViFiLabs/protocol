// Entry file for withdraw's refusal rule, its delivery stubbed to never revert and write nothing. Own file: its own delivery stub.

import "VifiUSDC_reverts.spec";
import "../setup/core/VifiUSDC_withdraw_refusal_cuts.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

use rule rvVuWithdrawRefusesMoreThanTheClaimableShares;
