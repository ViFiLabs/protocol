// A deposit or a mint naming the vault itself as its receiver is refused. Own file: by topic only.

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

// VU-RV-50: a deposit or a mint naming the vault itself as its receiver is refused.
rule rvVuADepositOrMintRefusesTheVaultAsReceiver(env e, bool byAssets, uint256 amount, address receiver) {
    setupVifiUSDCValidState(e);

    bool vaultReceiver = receiver == currentContract;

    if (byAssets) {
        deposit@withrevert(e, amount, receiver);
    } else {
        mint@withrevert(e, amount, receiver);
    }
    bool reverted = lastReverted;

    assert(vaultReceiver => reverted, "a deposit or a mint never mints to the vault itself");
}
