// A venue that lost its whole deposit leaves the list. Own file: its first rule is expected to fail.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/venues/MetaVifi_venue_delist_dead_venue_example_definitions.spec";

// --- high_level ---

// MV-HL-366: a venue is delisted only with a zero principal and a zero watermark.
// NOTE: The client's design document says so (D133), except for a venue written down to 0.
// NOTE: The code also lets a closed venue worth zero leave with its principal.
// UNSAFE: one currency and one closed venue that lost its whole deposit of 100,000 USDC.
rule hlMvAVenueIsDelistedOnlyWithNoPrincipalAndNoWatermark(env e) {
    setupMvDeadVenueExample(e);
    uint256 principalBefore = _AycVenueA.principalAt(_AycVenueA.stateCount());
    mathint watermarkBefore = ghostMvAycMarked256[_AycVenueA];

    _MetaVifi.delistAdapter(e, _AycVenueA);

    assert(principalBefore == 0 && watermarkBefore == 0, "the venue that left the list had nothing left in the books");
}

// --- reachability ---

// MV-RC-311: a dead venue can leave the list with its whole principal still booked.
rule rcMvADeadVenueCanLeaveTheListWithItsPrincipal(env e) {
    setupMvDeadVenueExample(e);

    _MetaVifi.delistAdapter(e, _AycVenueA);

    satisfy(_AycVenueA.principalAt(_AycVenueA.stateCount()) == MV_DEAD_VENUE_PRINCIPAL()
        && !ghostMvAycListed[_AycVenueA] && ghostMvAycVenuesLength == 0,
        "the list is empty and the adapter still counts the 100,000 USDC");
}
