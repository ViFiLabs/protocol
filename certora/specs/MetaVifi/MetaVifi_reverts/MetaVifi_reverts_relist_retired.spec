// A venue its delisting retired is never listed again. Own file: a delisting and a listing in one run.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// Whether a stand-in venue reports a principal at its current state, the basis a delisting retires the venue with.
function mvRelistReportsPrincipal(address venue) returns bool {
    if (venue == _AycVenueA) {
        return _AycVenueA.principalAt(_AycVenueA.stateCount()) != 0;
    }
    if (venue == _AycVenueB) {
        return _AycVenueB.principalAt(_AycVenueB.stateCount()) != 0;
    }
    return false;
}

// --- reverts ---

// MV-RV-245: a venue a delisting retired is refused when governance lists it again.
// NOTE: A delisting retires a venue that still reports a principal (AycLib.delistAdapter); the core has no view of the
// retired mark, so the rule runs the delisting and the new listing one after the other.
// UNSAFE: the forced delisting, which also retires a venue, is not checked
// UNSAFE: its example is borrowed, read, not run: a hand-made start, 100,000 USDC principal; we lose other starts
rule rvMvListAdapterRefusesAVenueItsDelistingRetired(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    bool retiring = mvRelistReportsPrincipal(venue);

    _MetaVifi.delistAdapter(e, venue);
    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(retiring => reverted, "a venue its delisting retired is never listed again");
}

// --- reachability ---

// MV-RC-232: a venue delisted without a principal can be listed again.
rule rcMvAVenueDelistedWithoutAPrincipalCanBeListedAgain(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    bool retiring = mvRelistReportsPrincipal(venue);

    _MetaVifi.delistAdapter(e, venue);
    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    satisfy(!retiring && !reverted, "a venue delisted without a principal is listed again");
}

// MV-RC-231: a venue that reports a principal can be delisted, and its next listing is refused.
rule rcMvAVenueDelistedWithAPrincipalIsRefusedAListing(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    bool retiring = mvRelistReportsPrincipal(venue);

    _MetaVifi.delistAdapter(e, venue);
    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    satisfy(retiring && reverted, "a venue delisted with a principal is refused a new listing");
}
