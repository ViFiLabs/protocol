// One claim while a venue loss is not booked yet, from one real start. Own file: its own core view.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_fixed_core_views_definitions.spec";
import "../setup/high_level/VifiUSDC_claim_wait_point_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The core's vaultLiquidity as its code has it: a residual of at most the dust is priced as none and leaves the loss
// marked (MetaVifi.vaultLiquidity).
override function mvVaultLiquidityCVL() returns (uint256, uint256, bool) {
    mathint priced = VU_FV_LOSS_UNMARKED() ? ghostMvCvlResidual256 : 0;
    mathint payableFloat = priced >= ghostMvCvlAU256 ? 0 : ghostMvCvlAU256 - priced;
    mathint backing = payableFloat < ghostMvCvlAResU256 ? payableFloat : ghostMvCvlAResU256;
    return (require_uint256(ghostMvCvlAResU256), require_uint256(backing), !VU_FV_LOSS_UNMARKED());
}

// --- high_level ---

// VU-HL-05b: from one real start, no claim under an unbooked loss stops another holder's claim.
// UNSAFE: one whole claim under one unbooked loss, sUSDS paying part at one recorded rate; we lose other starts
rule hlVuAClaimUnderAnUnbookedLossNeverStopsAnotherHoldersClaimFromOneStart(env e, address other) {
    SETUP_VU(e, e);
    setupVuClaimWait(e, other);
    uint256 otherBefore = claimableExt(e, 1, other);
    mathint floatBefore = ghostMvCvlAU256;

    uint256 assets = redeem(e, require_uint256(VU_WAIT_CLAIMANT_CAN_CLAIM()), e.msg.sender, e.msg.sender);
    vuWaitVenueAnswered(floatBefore, assets);

    assert(otherBefore > 0 => claimableExt(e, 1, other) > 0,
        "one holder's claim never leaves another holder with nothing to claim");
}

// --- reachability ---

// VU-RC-135: a claim can stop another holder's claim of 35,777 USDC while a loss is unbooked.
// UNSAFE: one whole claim under one unbooked loss, sUSDS paying part at one recorded rate; we lose other starts
rule rcVuAClaimUnderAnUnbookedLossCanStopAnotherHoldersClaim(env e, address other) {
    SETUP_VU(e, e);
    setupVuClaimWait(e, other);
    uint256 claimantBefore = claimableExt(e, 1, e.msg.sender);
    uint256 otherBefore = claimableExt(e, 1, other);
    mathint floatBefore = ghostMvCvlAU256;

    uint256 assets = redeem(e, claimantBefore, e.msg.sender, e.msg.sender);
    vuWaitVenueAnswered(floatBefore, assets);

    satisfy(to_mathint(claimantBefore) == VU_WAIT_CLAIMANT_CAN_CLAIM()
        && to_mathint(otherBefore) == VU_WAIT_OTHER_CAN_CLAIM()
        && to_mathint(assets) == VU_WAIT_CLAIM_ASSETS()
        && ghostERC20Balances128[_VifiUSDC.asset()][e.msg.sender] == VU_WAIT_CLAIM_ASSETS()
        && ghostMvCvlAU256 == 40177499998 && ghostMvCvlAResU256 == 35777500000
        && claimableExt(e, 1, other) == 0,
        "the claimant gets all 94,322.499999 USDC, and the other holder's 35,777.499999 can no longer be claimed");
}
