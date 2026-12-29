// The most venues the core lists at once. Own file: the scene leaves the length of the venue list free.

import "../../shared/math.spec";
import "../setup/venues/MetaVifi_venue_limit_definitions.spec";
import "../setup/core/MetaVifi_upgrade_surface.spec";

// --- reverts ---

// MV-RV-266: a venue listing is refused while four venues are listed.
rule rvMvListAdapterRefusesAFifthVenue(env e, address venue, DataTypes.AdmissionParams params) {
    mathint listed = _MetaVifi.adapterCount();

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(listed >= AYC_VENUE_LIMIT_MV_CVL() => reverted, "the core never lists a fifth venue");
}

// --- reachability ---

// MV-RC-286: a fourth venue can be listed.
rule rcMvAFourthVenueCanBeListed(env e, address venue, DataTypes.AdmissionParams params) {
    mathint listed = _MetaVifi.adapterCount();

    _MetaVifi.listAdapter(e, venue, params);

    satisfy(listed == AYC_VENUE_LIMIT_MV_CVL() - 1 && to_mathint(_MetaVifi.adapterCount()) == AYC_VENUE_LIMIT_MV_CVL(),
        "a listing completes on three venues and leaves four");
}
