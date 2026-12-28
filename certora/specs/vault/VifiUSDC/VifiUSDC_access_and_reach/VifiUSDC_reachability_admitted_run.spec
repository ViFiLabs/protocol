// Entry file for the redemption request reach over the vault's admitted start. Own file: that premise.

import "VifiUSDC_reachability.spec";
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

// The scene's valid-state setup word for word, then the vault's admitted start, the open epoch's cutoff a day or more
// per epoch and no request in an unopened epoch, so a witness starts from a state the vault holds.
override function setupVifiUSDCValidState(env e) {
    setupVifiUSDC(e);
    requireVifiUSDCInvariants(e);
    requireVifiUSDCAdmittedStart(e);
    requireInvariant openEpochCutoffAtLeastOneDayPerEpoch(e);
    require(forall uint64 ep. forall address c. ep > ghostVuEpochIndex64
            => ghostVuEpochSharesRequested256[ep] == 0 && ghostVuRequested256[ep][c] == 0,
        "SAFE: requestRedeem files a request only into the epoch rollOpenEpoch leaves open");
}

// NOTE: The rule as written, over the setup above.
use rule rcVuAnOwnerCanRequestARedemption;
