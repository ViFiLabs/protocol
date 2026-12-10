// With the vault funded and a loss above the dust unmarked, a redemption can empty another's claim. Own file: its own core views.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reachability_definitions.spec";
import "../setup/core/VifiUSDC_fixed_core_views_definitions.spec";

// The claim under an unmarked loss as a reach, restated for the fixed code: the core answers vaultLiquidity as the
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

// --- reachability ---

// VU-RC-16a: with the vault funded and a loss above the dust unmarked, a redemption can empty another's claim.
rule rcVuAClaimUnderALossAboveTheDustCanZeroAnotherControllersClaim(env e, uint256 shares, address receiver,
    address controller, address other, uint64 ep)
{
    setupVifiUSDCValidState(e);
    require(VU_FV_LOSS_UNMARKED(), "SCOPE: a loss above the dust awaits its mark");
    require(VU_FLOAT_COVERS_THE_RESERVATION(), "SCOPE: claims are open before the call");
    require(other != controller, "SCOPE: the witness reads a controller other than the claimant");
    require(claimableExt(e, ep, other) > 0, "SCOPE: the other controller has a claim open before the call");

    redeem(e, shares, receiver, controller);

    satisfy(claimableExt(e, ep, other) == 0,
        "a claim under an unmarked loss above the dust shuts another claimant out");
}
