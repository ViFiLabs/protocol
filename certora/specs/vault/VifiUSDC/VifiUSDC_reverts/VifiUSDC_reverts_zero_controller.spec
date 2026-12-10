// A redemption request naming the zero address as its controller is refused. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- reverts ---

// VU-RV-46: a redemption request naming the zero address as its controller is refused, since nobody could claim it.
rule rvVuRequestRedeemRefusesTheZeroController(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    bool noController = controller == 0;

    requestRedeem@withrevert(e, shares, controller, owner);
    bool reverted = lastReverted;

    assert(noController => reverted, "a request no controller can ever claim is never filed");
}
