// The vault report's backing while a loss is unbooked. Own file: new rules only.

import "MetaVifi_high_level_vault_liquidity_backing.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

// --- high_level ---

// MV-HL-72a: an unbooked loss lowers the report's backing below the held reservation by at most itself.
rule hlMvAnUnbookedLossLowersTheBackingBelowTheHeldReservationByAtMostItself(env e) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    assert(backing + residual >= MV_RESERVATION_THE_FLOAT_HOLDS(),
        "the report's backing and the unbooked loss together cover the reservation the float holds");
}
