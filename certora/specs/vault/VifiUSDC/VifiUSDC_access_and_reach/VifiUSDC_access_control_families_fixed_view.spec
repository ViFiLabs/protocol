// With an unrecorded loss above the dust, nothing sells shares or prices an epoch, but shares still transfer. Own file: its own core views.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";
import "../setup/core/VifiUSDC_access_control_families_definitions.spec";
import "../setup/core/VifiUSDC_fixed_core_views_definitions.spec";

// The function families over an unmarked loss restated for the fixed code: the core answers vaultLiquidity as the fixed
// view does, so a residual of at most the dust is no loss awaiting its mark, and the termination gate is bound.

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

// --- access_control ---

// VU-AC-14a: while a loss above the dust waits to be recorded, no call sells shares or prices an epoch.
rule acVuWhileALossAboveTheDustAwaitsItsMarkNoCallSellsSharesOrPricesAnEpoch(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    bool lossUnmarked = VU_FV_LOSS_UNMARKED();
    mathint supplyBefore = ghostERC20TotalSupply256[_VifiUSDC];
    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    bool pricedBefore = ghostVuEpochFulfilled[settlement];

    f(e, args);

    assert(lossUnmarked => ghostERC20TotalSupply256[_VifiUSDC] <= supplyBefore
        && (ghostVuEpochFulfilled[settlement] => pricedBefore),
        "an unrecorded loss above the dust lets no call sell shares or price");
}

// --- reachability ---

// VU-RC-38a: while a loss above the dust waits to be recorded, a holder can still transfer shares.
rule rcVuWhileALossAboveTheDustAwaitsItsMarkAHolderCanStillTransferShares(env e, address to, uint256 amount) {
    setupVifiUSDCValidState(e);

    bool lossUnmarked = VU_FV_LOSS_UNMARKED();

    transfer(e, to, amount);

    satisfy(lossUnmarked && amount > 0, "a share transfer goes through while a loss above the dust awaits its mark");
}
