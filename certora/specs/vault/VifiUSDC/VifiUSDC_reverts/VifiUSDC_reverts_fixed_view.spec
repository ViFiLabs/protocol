// While a loss above the dust waits to be recorded, pricing, deposits and mints are refused. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";
import "../setup/core/VifiUSDC_fixed_core_views_definitions.spec";

// The vault's refusals over an unmarked loss restated for the fixed code: the core answers vaultLiquidity as the
// fixed view does, so a residual of at most the dust is no loss awaiting its mark, and the termination gate is bound.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SAFE: the fix's termination gate, its answer and its revert free ghosts (MetaVifi.terminationPending)
override function vuCoreTerminationPendingCVL() returns bool {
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

// VU-RV-29a: an epoch cannot be priced while a loss above the dust waits to be recorded.
rule rvVuFulfillEpochRefusesWhileALossAboveTheDustAwaitsItsMark(env e) {
    setupVifiUSDCValidState(e);

    bool lossUnmarked = VU_FV_LOSS_UNMARKED();

    fulfillEpoch@withrevert(e);
    bool reverted = lastReverted;

    assert(lossUnmarked => reverted, "no epoch is priced over a loss above the dust not yet marked");
}

// VU-RV-37a: a deposit fails while a loss above the dust waits to be recorded.
rule rvVuDepositRefusesWhileALossAboveTheDustAwaitsItsMark(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool lossUnmarked = VU_FV_LOSS_UNMARKED();

    deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(lossUnmarked => reverted, "no deposit is priced over a loss above the dust not yet marked");
}

// VU-RV-38a: a mint fails while a loss above the dust waits to be recorded.
rule rvVuMintRefusesWhileALossAboveTheDustAwaitsItsMark(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    bool lossUnmarked = VU_FV_LOSS_UNMARKED();

    mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(lossUnmarked => reverted, "no mint is priced over a loss above the dust not yet marked");
}
