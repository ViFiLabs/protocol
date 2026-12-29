// What the liquidity report says while a marked loss stays pending, from one real start. Own file: expected to fail.

import "MetaVifi_high_level_vault_liquidity_backing.spec";
import "../setup/waterfall/MetaVifi_pending_loss_point_definitions.spec";

// --- high_level ---

// MV-HL-58b: from one real start, a loss past the vault's claim leaves the reserved float drawable.
// UNSAFE: one vault, one day after its venue loss was marked; we lose other starts
rule hlMvALossPastTheVaultClaimLeavesTheReservedFloatDrawableFromOneStart(env e) {
    setupMvPendingLoss(e);

    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    assert(residual > vaultClaim => drawCeiling >= ghostMvAResU256,
        "the draw ceiling still covers every reserved dollar");
}

// --- reachability ---

// MV-RC-306: a marked loss can stay pending while the vault's redeemers wait for 199,500 USDC.
// UNSAFE: one vault, one day after its venue loss was marked; we lose other starts
rule rcMvAMarkedLossCanStayPendingWhileTheRedeemersWait(env e) {
    setupMvPendingLoss(e);
    requireMetaVifiInvariants(e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    uint256 drawCeiling = _MetaVifi.maxDraw(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    satisfy(to_mathint(residual) == MV_PENDING_LOSS() && vaultClaim == 1 && !lossMarked
        && to_mathint(reserved) == MV_PENDING_RESERVED()
        && to_mathint(backing) == MV_PENDING_RESERVED() - MV_PENDING_LOSS() && drawCeiling == backing,
        "198,362.63 USDC stands behind the 199,500 owed to redeemers, and the vault's claim is one raw unit");
}
