// Deposit, mint and epoch fees reach at least their bps of gross. Own file: by topic only.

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

// --- high_level ---

// VU-HL-90: with no time fee, a mint charges at least its full entry fee rate.
rule hlVuAMintChargesAtLeastItsEntryFeeRate(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    mathint pendingBefore = ghostVuPendingFees256;
    mathint treasuryBefore = ghostMvCvlTU256;
    mathint entryBps = ghostVuEntryFeeBps16;
    bool noTimeFees = ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;

    uint256 assets = mint(e, shares, receiver);

    mathint fee = (ghostVuPendingFees256 - pendingBefore) + (ghostMvCvlTU256 - treasuryBefore);
    assert(noTimeFees => fee * BPS_VU_CVL() >= assets * entryBps,
        "a mint's fee is never below its bps of the mint's gross");
}

// VU-HL-91: an epoch strike's exit fee is at least its bps of the batch's gross obligations.
rule hlVuAStrikeChargesAtLeastItsExitFeeRate(env e, uint64 ep) {
    setupVifiUSDCValidState(e);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint exitBps = ghostVuEpochExitFeeBps16[ep];

    fulfillEpoch(e);

    mathint gross = ghostVuEpochSharesRequested256[ep] * ghostVuEpochPE256[ep] / SHARE_PRICE_TO_USDC_VU_CVL();
    mathint fee = gross - ghostVuEpochObligation256[ep];
    assert(!pricedBefore && ghostVuEpochFulfilled[ep] => fee * BPS_VU_CVL() >= gross * exitBps,
        "a strike's fee is never below its bps of the batch's gross");
}

// VU-HL-84: with no time fee, a deposit charges at least its full entry fee rate.
rule hlVuADepositChargesAtLeastItsEntryFeeRate(env e, uint256 assets, address receiver) {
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

// --- reachability ---
