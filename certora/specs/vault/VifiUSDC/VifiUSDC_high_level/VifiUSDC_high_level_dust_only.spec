// Dust clearing closes only priced requests worth less than one smallest USDC unit. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_high_level_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-HL-37: dust clearing closes only priced requests worth less than one smallest USDC unit.
// NOTE: The clearing loop is checked over lists of at most two entries.
rule hlVuDustClearingDischargesOnlyWhatCannotPay(env e, address controller, uint64 ep) {
    setupVifiUSDCValidState(e);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint claimedBefore = ghostVuClaimed256[ep][controller];
    uint256 remaining = require_uint256(ghostVuRequested256[ep][controller] - claimedBefore);
    mathint payable = settlementAssetsExt(e, ep, remaining);

    clearDust(e, controller);

    assert(ghostVuClaimed256[ep][controller] > claimedBefore => pricedBefore && payable == 0,
        "only a request worth less than one raw unit is cleared as dust");
}
