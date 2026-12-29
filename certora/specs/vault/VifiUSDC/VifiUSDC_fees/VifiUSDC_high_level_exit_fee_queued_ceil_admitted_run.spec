// Entry file for the queued exit fee rule rounded up, the vault's clocks as written. Own file: its admitted start.

import "VifiUSDC_high_level_exit_fee_queued_ceil.spec";
import "../VifiUSDC_state/VifiUSDC_valid_state_epoch_bound.spec";
import "../setup/core/VifiUSDC_admitted_start_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The scene's valid-state setup word for word, then the vault's admitted start, so a counterexample does not start
// from a state the vault never holds.
override function setupVifiUSDCValidState(env e) {
    setupVifiUSDC(e);
    requireVifiUSDCInvariants(e);
    requireVifiUSDCAdmittedStart(e);
    requireInvariant openEpochCutoffAtLeastOneDayPerEpoch(e);
}

// Each later call's env under the first call's premises: the scene's env bounds, its block time among them, and the
// fee clock not past that time, so no call runs at a time the vault's clock cannot hold.
override function setupVifiUSDCLaterCallEnv(env e) {
    setupEnv(e);
    requireVuFeeClockNotPastTheCall(e);
}

// NOTE: The rule as written, over the setup above.
use rule hlVuAnExitFeeChangeLeavesQueuedSharesAtTheirRequestFeeRoundedUp;
