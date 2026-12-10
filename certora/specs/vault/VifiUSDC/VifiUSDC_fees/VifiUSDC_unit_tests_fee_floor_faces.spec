// A mint's entry fee and an epoch's exit fee reach at least their bps of the gross, and when they can fall short. Own file: by topic only.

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

// VU-UT-36: with no time fee a mint's entry fee is at least its bps of its gross, none left with the payer.
rule utVuAMintChargesAtLeastItsEntryFeeRate(env e, uint256 shares, address receiver) {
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

// VU-UT-37: an epoch strike's exit fee is at least its bps of the batch's gross obligations.
rule utVuAStrikeChargesAtLeastItsExitFeeRate(env e, uint64 ep) {
    setupVifiUSDCValidState(e);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint exitBps = ghostVuExitFeeBps16;

    fulfillEpoch(e);

    mathint gross = ghostVuEpochSharesRequested256[ep] * ghostVuEpochPE256[ep] / SHARE_PRICE_TO_USDC_VU_CVL();
    mathint fee = gross - ghostVuEpochObligation256[ep];
    assert(!pricedBefore && ghostVuEpochFulfilled[ep] => fee * BPS_VU_CVL() >= gross * exitBps,
        "a strike's fee is never below its bps of the batch's gross");
}

// --- reachability ---

// VU-RC-21: with no time-based fees, a mint can charge less entry fee than its rate applied to its gross.
rule rcVuAMintCanChargeBelowItsEntryFeeRate(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    mathint pendingBefore = ghostVuPendingFees256;
    mathint treasuryBefore = ghostMvCvlTU256;
    mathint entryBps = ghostVuEntryFeeBps16;
    bool noTimeFees = ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;

    uint256 assets = mint(e, shares, receiver);

    mathint fee = (ghostVuPendingFees256 - pendingBefore) + (ghostMvCvlTU256 - treasuryBefore);
    satisfy(noTimeFees && fee * BPS_VU_CVL() < assets * entryBps, "a mint books less than its entry fee rate");
}

// VU-RC-22: pricing an epoch can charge less exit fee than its rate applied to the gross payout.
rule rcVuAStrikeCanChargeBelowItsExitFeeRate(env e, uint64 ep) {
    setupVifiUSDCValidState(e);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint exitBps = ghostVuExitFeeBps16;

    fulfillEpoch(e);

    mathint gross = ghostVuEpochSharesRequested256[ep] * ghostVuEpochPE256[ep] / SHARE_PRICE_TO_USDC_VU_CVL();
    mathint fee = gross - ghostVuEpochObligation256[ep];
    satisfy(!pricedBefore && ghostVuEpochFulfilled[ep] && fee * BPS_VU_CVL() < gross * exitBps,
        "a strike books less than its exit fee rate");
}
