// A redemption request's id is never zero, with its reach. Own file: by topic only.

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

// VU-UT-54: a redemption request's id is never zero.
rule utVuARedemptionRequestsIdIsNeverZero(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    uint256 requestId = requestRedeem(e, shares, controller, owner);

    assert(requestId >= 1, "a request's id is at least the first epoch");
}

// VU-RC-93: a redemption request can complete and hand back its id.
rule rcVuARedemptionRequestCanHandBackItsId(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    uint256 requestId = requestRedeem(e, shares, controller, owner);

    satisfy(requestId >= 1, "a request completes and hands back its id");
}
