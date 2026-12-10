// A redemption request with the vault as its controller is refused, and whether one can be filed so. Own file: by topic only.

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

// VU-RV-47: a redemption request naming the vault as its controller is refused, since no caller can claim it.
rule rvVuRequestRedeemRefusesTheVaultAsController(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    bool vaultController = controller == currentContract;

    requestRedeem@withrevert(e, shares, controller, owner);
    bool reverted = lastReverted;

    assert(vaultController => reverted, "a request only the vault could claim is never filed");
}

// --- reachability ---

// VU-RC-20: a redemption request can be filed with the vault itself as its claimant.
rule rcVuRequestRedeemCanFileTheVaultAsController(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    requestRedeem(e, shares, controller, owner);

    satisfy(controller == currentContract, "a request is filed with the vault as its controller");
}
