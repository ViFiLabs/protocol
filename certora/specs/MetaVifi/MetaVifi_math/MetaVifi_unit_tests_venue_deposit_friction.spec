// A venue deposit books the rest of its amount and the venue's loss as friction. Own file: its own definitions.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/venues/MetaVifi_unit_tests_venue_deposit_friction_definitions.spec";

// --- unit_tests ---

// MV-UT-179: a venue deposit books as friction exactly the rest of its amount plus all the value the venue lost.
rule utMvAVenueDepositBooksTheRestAndTheWholeLossAsFriction(env e, address venue, uint256 amount) {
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

    _MetaVifi.deployIdle(e, venue, amount);

    mathint rise = after > before ? after - before : 0;
    mathint fall = before > after ? before - after : 0;
    mathint kept = rise < to_mathint(amount) ? rise : to_mathint(amount);
    assert(floatBefore - ghostMvAU256 == amount - kept + fall,
        "the float pays the deposit's unkept rest and every dollar the venue lost across it");
}
