// Entry file for the open epoch's cutoff bound, the core, keeper and governance as models. Own file: each run verifies one entry file.

import "VifiUSDC_valid_state_solo.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_valid_state_signer.spec";
import "VifiUSDC_valid_state_epoch_bound.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

use invariant openEpochCutoffAtLeastOneDayPerEpoch;
