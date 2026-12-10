// A redemption request returns as its id the epoch its shares joined, never epoch zero. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- unit_tests ---

// VU-UT-34: a redemption request returns as its id the epoch its shares joined, never epoch zero.
rule utVuARequestReturnsTheEpochItJoinedAsItsId(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    uint256 requestId = requestRedeem(e, shares, controller, owner);

    assert(to_mathint(requestId) == to_mathint(ghostVuEpochIndex64) && requestId != 0,
        "a request's id is the open epoch its shares joined, never zero");
}
