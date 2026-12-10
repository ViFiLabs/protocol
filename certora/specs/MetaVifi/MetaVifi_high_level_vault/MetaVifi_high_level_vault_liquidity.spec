// The vault liquidity report reads the live float. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-147: vaultLiquidity's three answers are computed from the live float, reservation and unbooked loss.
rule utMvVaultLiquidityAnswersFromTheLiveFloatReservationAndLoss(env e) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint payableFloat = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;
    mathint cappedFloat = payableFloat < ghostMvAResU256 ? payableFloat : ghostMvAResU256;

    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    assert(reserved == ghostMvAResU256 && backing == cappedFloat && lossMarked == (residual == 0),
        "the reservation, the float net of the loss up to it, and a zero loss");
}
