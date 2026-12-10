// A delisting is refused while the venue does not answer. Own file: by topic only; it could join reverts_hub_and_binders.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// Whether a stand-in venue refuses its valuation read at its current state.
function mvRefusesValuation(address venue) returns bool {
    if (venue == _AycVenueA) {
        return _AycVenueA.refusesValuationAt(_AycVenueA.stateCount());
    }
    if (venue == _AycVenueB) {
        return _AycVenueB.refusesValuationAt(_AycVenueB.stateCount());
    }
    return false;
}

// MV-RV-146: a venue delisting is refused while the venue does not answer its valuation.
rule rvMvDelistAdapterRefusesAVenueThatDoesNotAnswer(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool unreadable = mvRefusesValuation(venue);

    _MetaVifi.delistAdapter@withrevert(e, venue);

    assert(unreadable => lastReverted, "no venue leaves the list unread");
}
