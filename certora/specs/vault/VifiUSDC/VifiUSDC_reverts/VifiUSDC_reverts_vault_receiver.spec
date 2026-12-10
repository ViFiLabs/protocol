// A claim naming the vault itself as its receiver is refused. Own file: by topic only.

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

// VU-RV-49: a redemption or withdrawal claim naming the vault as its receiver is refused: no one takes that payout.
rule rvVuAClaimRefusesTheVaultAsReceiver(env e, bool byShares, uint256 amount, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    bool vaultReceiver = receiver == currentContract;

    if (byShares) {
        redeem@withrevert(e, amount, receiver, controller);
    } else {
        withdraw@withrevert(e, amount, receiver, controller);
    }
    bool reverted = lastReverted;

    assert(vaultReceiver => reverted, "a claim never pays the vault itself");
}
