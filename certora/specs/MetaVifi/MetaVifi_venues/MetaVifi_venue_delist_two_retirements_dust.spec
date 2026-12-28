// How far two venues retired with their basis can pass the rounding reserve. Own file: the first spec stays as it is.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/venues/MetaVifi_venue_delist_two_retirements_dust_definitions.spec";

// --- high_level ---

// MV-HL-313a: two venues retired with their basis take at most three raw units past the reserve.
// NOTE: Each retirement is checked against the whole reserve, so the second can pass it by its own watermark.
rule hlMvTwoRetiredVenuesTakeAtMostThreeUnitsPastTheReserve(env e) {
    setupMvTwoRetirementsDust(e);

    mathint reserveBefore = currentContract.ayc.roundingReserve;
    mathint markA = ghostMvAycMarked256[_AycVenueA];
    mathint markB = ghostMvAycMarked256[_AycVenueB];

    _MetaVifi.delistAdapter(e, _AycVenueA);
    _MetaVifi.delistAdapter(e, _AycVenueB);

    assert(markA + markB <= reserveBefore + 3, "two retirements pass the reserve by three raw units at most");
}

// --- reachability ---

// MV-RC-251a: two venues retired with their basis can take more watermark than the rounding reserve.
// NOTE: Two deposits of two raw units and a loss at each venue lead here.
rule rcMvTwoRetiredVenuesCanTakeMoreThanTheReserve(env e) {
    setupMvTwoRetirementsDust(e);

    mathint reserveBefore = currentContract.ayc.roundingReserve;
    mathint markA = ghostMvAycMarked256[_AycVenueA];
    mathint markB = ghostMvAycMarked256[_AycVenueB];

    _MetaVifi.delistAdapter(e, _AycVenueA);
    _MetaVifi.delistAdapter(e, _AycVenueB);

    satisfy(reserveBefore == 1 && markA == 1 && markB == 1, "both venues retire: two units taken, a reserve of one");
}
