// While a termination is pending, pricing, deposits and mints are refused. Own file: the gate's reads are counted.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";
import "../setup/core/VifiUSDC_fixed_core_views_definitions.spec";

// The fixed core's views as the fixed-view reverts read them, and a count of the vault's reads of the termination
// gate, so the reach can show each call get as far as the gate.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// How many times the vault has read the termination gate; it survives a reverted call.
persistent ghost mathint ghostVuTpGateReads;

// SAFE: the fix's termination gate, its answer and its revert free ghosts (MetaVifi.terminationPending); each read
// is counted before it answers.
override function vuCoreTerminationPendingCVL() returns bool {
    ghostVuTpGateReads = ghostVuTpGateReads + 1;
    return vuFvTerminationPendingCVL();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The fixed core's vaultLiquidity in place of the model's audited one: a residual of at most the dust is priced as
// none and leaves the loss marked (MetaVifi.vaultLiquidity).
override function mvVaultLiquidityCVL() returns (uint256, uint256, bool) {
    mathint priced = VU_FV_LOSS_UNMARKED() ? ghostMvCvlResidual256 : 0;
    mathint payableFloat = priced >= ghostMvCvlAU256 ? 0 : ghostMvCvlAU256 - priced;
    mathint backing = payableFloat < ghostMvCvlAResU256 ? payableFloat : ghostMvCvlAResU256;
    return (require_uint256(ghostMvCvlAResU256), require_uint256(backing), !VU_FV_LOSS_UNMARKED());
}

// --- reverts ---

// VU-RV-62: an epoch cannot be priced while a termination is pending.
rule rvVuFulfillEpochRefusesWhileATerminationIsPending(env e) {
    setupVifiUSDCValidState(e);

    bool pending = ghostVuFvTerminationPending;

    fulfillEpoch@withrevert(e);
    bool reverted = lastReverted;

    assert(pending => reverted, "no epoch is priced while a termination is pending");
}

// VU-RV-63: a deposit fails while a termination is pending.
rule rvVuDepositRefusesWhileATerminationIsPending(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool pending = ghostVuFvTerminationPending;

    deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(pending => reverted, "no deposit goes through while a termination is pending");
}

// VU-RV-64: a mint fails while a termination is pending.
rule rvVuMintRefusesWhileATerminationIsPending(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    bool pending = ghostVuFvTerminationPending;

    mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(pending => reverted, "no mint goes through while a termination is pending");
}

// --- reach ---

// VU-RC-56: with a termination pending and its gate answering, a pricing, a deposit and a mint each reach the gate.
rule rcVuEachPricingDoorReachesTheTerminationGate(env e, uint256 assets, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    require(ghostVuTpGateReads == 0, "SCOPE: no gate read before the calls");

    bool pending = ghostVuFvTerminationPending;
    bool answers = !ghostVuFvTerminationReverts;

    fulfillEpoch@withrevert(e);
    bool pricingRefused = lastReverted;
    mathint readsAfterPricing = ghostVuTpGateReads;

    deposit@withrevert(e, assets, receiver);
    bool depositRefused = lastReverted;
    mathint readsAfterDeposit = ghostVuTpGateReads;

    mint@withrevert(e, shares, receiver);
    bool mintRefused = lastReverted;
    mathint readsAfterMint = ghostVuTpGateReads;

    satisfy(
        pending && answers && pricingRefused && depositRefused && mintRefused
            && readsAfterPricing == 1 && readsAfterDeposit == 2 && readsAfterMint == 3,
        "each door reads the gate while a termination is pending"
    );
}
