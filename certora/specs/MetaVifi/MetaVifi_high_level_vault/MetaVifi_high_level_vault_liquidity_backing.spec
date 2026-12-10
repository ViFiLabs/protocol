// The liquidity report's backing against the reservation the float holds. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// The part of the vault's reservation the float holds: the reservation, capped at the float.
definition MV_RESERVATION_THE_FLOAT_HOLDS() returns mathint =
    ghostMvAU256 < ghostMvAResU256 ? ghostMvAU256 : ghostMvAResU256;

// --- high_level ---

// MV-HL-72: an unbooked loss never lowers the liquidity report's backing below the reservation the float holds.
rule hlMvAnUnbookedLossNeverLowersTheBackingBelowTheHeldReservation(env e) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    assert(to_mathint(backing) >= MV_RESERVATION_THE_FLOAT_HOLDS(),
        "the report backs every reserved dollar the float holds, whatever the unbooked loss");
}

// --- reachability ---

// MV-RC-88: the liquidity report can read backing below the reservation the float holds.
rule rcMvTheLiquidityReportCanReadBackingBelowTheHeldReservation(env e) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    satisfy(to_mathint(backing) < MV_RESERVATION_THE_FLOAT_HOLDS(),
        "a loss past the free float leaves part of the held reservation unbacked in the report");
}
