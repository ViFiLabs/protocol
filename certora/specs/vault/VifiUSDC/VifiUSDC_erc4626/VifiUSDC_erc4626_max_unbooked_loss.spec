// The redemption and withdrawal limits while a venue loss is unbooked. Own file: the core's own liquidity answer
// replaces the model's here.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";
import "../setup/core/VifiUSDC_fixed_core_views_definitions.spec";
import "../setup/core/VifiUSDC_new_deployment_definitions.spec";
import "../setup/core/VifiUSDC_venue_loss_walk_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SAFE: the termination gate, its answer and its revert free ghosts (MetaVifi.terminationPending)
override function vuCoreTerminationPendingCVL() returns bool {
    return vuFvTerminationPendingCVL();
}

// The core's vaultLiquidity in place of the model's: a residual of at most the dust is priced as none and leaves the
// loss marked (MetaVifi.vaultLiquidity).
override function mvVaultLiquidityCVL() returns (uint256, uint256, bool) {
    mathint priced = VU_FV_LOSS_UNMARKED() ? ghostMvCvlResidual256 : 0;
    mathint payableFloat = priced >= ghostMvCvlAU256 ? 0 : ghostMvCvlAU256 - priced;
    mathint backing = payableFloat < ghostMvCvlAResU256 ? payableFloat : ghostMvCvlAResU256;
    return (require_uint256(ghostMvCvlAResU256), require_uint256(backing), !VU_FV_LOSS_UNMARKED());
}

// --- reachability ---

// VU-RC-61: from a new vault, both limits can offer a whole claim under an unbooked loss.
// NOTE: Before the loss no venue gains or loses, so each mark on the way leaves the core's books as they are.
rule rcVuANewVaultCanOfferAWholeClaimUnderAnUnbookedLoss(env eDeposit, env eRequest, env eFulfill, env e,
    address user, address venue)
{
    setupVifiUSDCValidState(eDeposit);
    requireNewlyDeployedVault();
    requireNewlyDeployedCore();
    requireNewVaultClockAndEmptyQueue(user);
    setupEnv(eRequest);
    setupEnv(eFulfill);
    setupEnv(e);
    require(ghostVuLastFeeAccrual64 <= eDeposit.block.timestamp
        && eDeposit.block.timestamp <= eRequest.block.timestamp
        && eRequest.block.timestamp <= eFulfill.block.timestamp
        && eFulfill.block.timestamp <= e.block.timestamp,
        "SCOPE: the deploy, the deposit, the request, the fulfilment and the views, in time order");
    require(eDeposit.msg.sender == user && eRequest.msg.sender == user,
        "SCOPE: one user deposits and asks to redeem");

    // 100,000 USDC deposited, 50,000 of it placed in a venue, shares worth 10,000 USDC queued and priced.
    uint256 assets = 100000000000;
    uint256 placed = 50000000000;
    uint256 queued = 10000000000000000000000;
    uint256 loss = 1000000000;
    deposit(eDeposit, assets, user);
    placeFloatInVenueCVL(venue, placed);
    requestRedeem(eRequest, queued, user, user);
    fulfillEpoch(eFulfill);
    // The venue loses 1,000 USDC and nobody marks it.
    loseVenueValueCVL(loss);

    uint256 redeemLimit = maxRedeem(e, user);
    uint256 withdrawLimit = maxWithdraw(e, user);

    satisfy(VU_FV_LOSS_UNMARKED() && redeemLimit == queued && to_mathint(withdrawLimit) == 10000000000,
        "both limits offer the whole claim while a loss awaits its mark");
}
