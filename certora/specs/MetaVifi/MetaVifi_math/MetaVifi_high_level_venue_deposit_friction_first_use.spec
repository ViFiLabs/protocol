// A venue deposit's friction with the first-use rounding reserve. Own file: a restated twin, the booked closures stay.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/venues/MetaVifi_high_level_venue_deposit_friction_definitions.spec";

// SAFE: retyped AYC_ROUNDING_DUST of MetaVifi.sol, AYC_ROUNDING_UNIT of IBaseAYCAdapter.sol (one raw unit).
definition AYC_ROUNDING_DUST_FR_CVL() returns mathint = 1;

// --- high_level ---

// MV-HL-280a: a venue deposit's friction is its unkept rest, the value lost and a first-use reserve.
// NOTE: On the venue's first deposit the float also lifts the rounding reserve to the liability less the dust.
rule hlMvAVenueDepositBooksTheRestTheWholeLossAndTheFirstUseReserveAsFriction(env e, address venue, uint256 amount) {
    SETUP_MV(e, e);

    uint256 sA = _AycVenueFrA.stateCount();
    uint256 sB = _AycVenueFrB.stateCount();
    require(sA < max_uint256 && sB < max_uint256, "SAFE: each stand-in's state counter has a next state");
    bool isA = venue == _AycVenueFrA;
    mathint before = isA ? _AycVenueFrA.valuationAt(sA) : _AycVenueFrB.valuationAt(sB);
    mathint after = isA
        ? _AycVenueFrA.valuationAt(require_uint256(sA + 1))
        : _AycVenueFrB.valuationAt(require_uint256(sB + 1));
    mathint floatBefore = ghostMvAU256;
    bool covered = currentContract.ayc.roundingCovered[venue];
    mathint liability = currentContract.ayc.roundingLiability + currentContract.ayc.roundingBound[venue];
    mathint required = liability > AYC_ROUNDING_DUST_FR_CVL() ? liability - AYC_ROUNDING_DUST_FR_CVL() : 0;
    mathint reserve = currentContract.ayc.roundingReserve;

    _MetaVifi.deployIdle(e, venue, amount);

    mathint rise = after > before ? after - before : 0;
    mathint fall = before > after ? before - after : 0;
    mathint kept = rise < to_mathint(amount) ? rise : to_mathint(amount);
    mathint topUp = !covered && required > reserve ? required - reserve : 0;
    assert(floatBefore - ghostMvAU256 == amount - kept + fall + topUp,
        "the float pays the deposit's unkept rest, the venue's fall and a first use's reserve top-up");
}
