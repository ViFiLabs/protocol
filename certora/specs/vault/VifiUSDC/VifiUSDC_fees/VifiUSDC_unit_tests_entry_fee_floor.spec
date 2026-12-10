// A deposit's entry fee is at least its bps of the deposit, so none of the fee stays with the payer. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_fixed_core_views_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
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

// --- unit_tests ---

// VU-UT-29: with no time fee a deposit's entry fee is at least its bps of the deposit, none left with the payer.
rule utVuADepositChargesAtLeastItsEntryFeeRate(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    mathint pendingBefore = ghostVuPendingFees256;
    mathint treasuryBefore = ghostMvCvlTU256;
    mathint entryBps = ghostVuEntryFeeBps16;
    bool noTimeFees = ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;

    deposit(e, assets, receiver);

    mathint fee = (ghostVuPendingFees256 - pendingBefore) + (ghostMvCvlTU256 - treasuryBefore);
    assert(noTimeFees => fee * BPS_VU_CVL() >= assets * entryBps,
        "a deposit's fee is never below its bps of the deposit");
}
