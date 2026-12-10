// A claim, a deposit or a mint naming a receiver other than the vault can go through. Own file: by topic only.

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

// --- reachability ---

// VU-RC-49: a redemption claim naming a receiver other than the vault can go through.
rule rcVuARedemptionToAnotherReceiverCanGoThrough(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    redeem(e, shares, receiver, controller);

    satisfy(receiver != currentContract, "a redemption pays a receiver other than the vault");
}

// VU-RC-50: a withdrawal claim naming a receiver other than the vault can go through.
rule rcVuAWithdrawalToAnotherReceiverCanGoThrough(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    withdraw(e, assets, receiver, controller);

    satisfy(receiver != currentContract, "a withdrawal pays a receiver other than the vault");
}

// VU-RC-51: a deposit naming a receiver other than the vault can go through.
rule rcVuADepositToAnotherReceiverCanGoThrough(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    deposit(e, assets, receiver);

    satisfy(receiver != currentContract, "a deposit mints to a receiver other than the vault");
}

// VU-RC-52: a mint naming a receiver other than the vault can go through.
rule rcVuAMintToAnotherReceiverCanGoThrough(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    mint(e, shares, receiver);

    satisfy(receiver != currentContract, "a mint goes to a receiver other than the vault");
}
