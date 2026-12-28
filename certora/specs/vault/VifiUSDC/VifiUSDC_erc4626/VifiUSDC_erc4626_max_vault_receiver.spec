// The deposit and mint limits when the receiver is the vault itself. Own file: its rule is expected to fail.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";
import "../setup/core/VifiUSDC_fixed_core_views_definitions.spec";
import "../setup/core/VifiUSDC_new_deployment_definitions.spec";
import "../setup/core/VifiUSDC_max_vault_receiver_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SAFE: the termination gate, its answer and its revert free ghosts (MetaVifi.terminationPending)
override function vuCoreTerminationPendingCVL() returns bool {
    return vuFvTerminationPendingCVL();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The core's vaultLiquidity in place of the model's: a residual of at most the dust is priced as none and leaves the
// loss marked (MetaVifi.vaultLiquidity).
override function mvVaultLiquidityCVL() returns (uint256, uint256, bool) {
    mathint priced = VU_FV_LOSS_UNMARKED() ? ghostMvCvlResidual256 : 0;
    mathint payableFloat = priced >= ghostMvCvlAU256 ? 0 : ghostMvCvlAU256 - priced;
    mathint backing = payableFloat < ghostMvCvlAResU256 ? payableFloat : ghostMvCvlAResU256;
    return (require_uint256(ghostMvCvlAResU256), require_uint256(backing), !VU_FV_LOSS_UNMARKED());
}

// --- erc4626 ---

// ERC4626-26: the deposit and mint limits are zero when the receiver is the vault itself.
// "MUST return the maximum amount of assets deposit would allow to be deposited for receiver and not cause a revert."
// UNSAFE: one newly launched vault that nobody has used yet.
rule maxDepositAndMaxMintAreZeroForTheVaultItself(env e) {
    setupVifiUSDCValidState(e);
    setupVuJustLaunched(e);

    uint256 depositLimit = maxDeposit(e, _VifiUSDC);
    uint256 mintLimit = maxMint(e, _VifiUSDC);

    assert(depositLimit == 0 && mintLimit == 0, "no limit offers what the vault would refuse to take");
}

// --- reachability ---

// VU-RC-60: a newly deployed vault can answer unlimited deposits and mints for itself as receiver.
rule rcVuANewVaultOffersItselfUnlimitedDepositsAndMints(env e) {
    setupVifiUSDCValidState(e);
    requireNewlyDeployedVault();
    requireNewlyDeployedCore();

    uint256 depositLimit = maxDeposit(e, _VifiUSDC);
    uint256 mintLimit = maxMint(e, _VifiUSDC);

    satisfy(depositLimit == max_uint256 && mintLimit == max_uint256,
        "both views answer the largest number for the vault's own address");
}
