// A redemption request with the vault as its controller is refused. Own file: by topic only.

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

// VU-RV-47: a redemption request naming the vault as its controller is refused.
rule rvVuRequestRedeemRefusesTheVaultAsController(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    bool vaultController = controller == currentContract;

    requestRedeem@withrevert(e, shares, controller, owner);
    bool reverted = lastReverted;

    assert(vaultController => reverted, "a request only the vault could claim is never filed");
}

// --- reachability ---
