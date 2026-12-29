// A delisting's list order and a sweep refused with revert data. Own file: the core's revert scene, two venues.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

methods {
    function AycVenueStandIn.refusesSweepAt(uint256) external returns (bool) envfree;
}

// --- high_level ---

// MV-HL-319: delisting one of two listed venues leaves the other at the head of the list.
// NOTE: Two listed venues are this model's limit, so the order kept is the one venue left; the core allows four.
rule hlMvADelistingKeepsTheOtherVenuesOrder(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    mathint lengthBefore = ghostMvAycVenuesLength;
    address first = ghostMvAycVenuesElements[0];
    address second = ghostMvAycVenuesElements[1];
    require(lengthBefore > 1 && first != second && (venue == first || venue == second),
        "SCOPE: two venues at the list's head, the one delisted among them");
    address other = venue == first ? second : first;

    _MetaVifi.delistAdapter(e, venue);

    assert(ghostMvAycVenuesLength == lengthBefore - 1 && ghostMvAycVenuesElements[0] == other,
        "the list loses one entry and the other venue heads it");
}

// --- reachability ---

// MV-RC-264: a delisting can complete when the venue refuses its sweep with revert data.
rule rcMvADelistingCanCompleteWhenItsSweepIsRefusedWithData(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    // The delisting's reads move no state, so the sweep is asked at the state the venue starts from
    uint256 s = _AycVenueA.stateCount();
    // A zero principal skips the retirement, so the sweep is asked
    bool sweepAsked = _AycVenueA.principalAt(s) == 0;
    // The stand-in refuses with VenueRefuses(), four bytes of revert data
    bool refused = _AycVenueA.refusesSweepAt(s);

    _MetaVifi.delistAdapter(e, _AycVenueA);

    satisfy(sweepAsked && refused, "a delisting completes past a sweep refused with revert data");
}
