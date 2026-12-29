// The vault liquidity report with the rounding dust. Own file: a restated twin, the booked closures stay.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
// One answer per venue in a rule: the rule reads the unbooked loss twice, by two views, and writes nothing between.
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

// SAFE: retyped AYC_ROUNDING_DUST of MetaVifi.sol, AYC_ROUNDING_UNIT of IBaseAYCAdapter.sol (one raw unit).
definition AYC_ROUNDING_DUST_VL_CVL() returns mathint = 1;

// MV-HL-256a: vault liquidity reads float, reservation and unbooked loss, taking a one unit loss as none.
rule hlMvVaultLiquidityAnswersFromTheLiveFloatReservationAndLossAboveTheDust(env e) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint pricedResidual = to_mathint(residual) > AYC_ROUNDING_DUST_VL_CVL() ? to_mathint(residual) : 0;
    mathint payableFloat = ghostMvAU256 > pricedResidual ? ghostMvAU256 - pricedResidual : 0;
    mathint cappedFloat = payableFloat < ghostMvAResU256 ? payableFloat : ghostMvAResU256;

    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    assert(reserved == ghostMvAResU256 && backing == cappedFloat
        && lossMarked == (to_mathint(residual) <= AYC_ROUNDING_DUST_VL_CVL()),
        "the reservation, the float net of a loss above the dust up to it, and a loss within the dust");
}
