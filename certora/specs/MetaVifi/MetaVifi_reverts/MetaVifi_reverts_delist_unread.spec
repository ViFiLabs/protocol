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

// Whether a stand-in venue still holds a position the core cannot rule out: a principal read that refuses, a nonzero
// principal, or a nonzero watermark.
function mvHoldsAPosition(address venue) returns bool {
    if (venue == _AycVenueA) {
        uint256 sA = _AycVenueA.stateCount();
        return _AycVenueA.refusesPrincipalAt(sA) || _AycVenueA.principalAt(sA) != 0
            || ghostMvAycMarked256[_AycVenueA] != 0;
    }
    if (venue == _AycVenueB) {
        uint256 sB = _AycVenueB.stateCount();
        return _AycVenueB.refusesPrincipalAt(sB) || _AycVenueB.principalAt(sB) != 0
            || ghostMvAycMarked256[_AycVenueB] != 0;
    }
    return false;
}

// MV-RV-146: a venue delisting is refused while the venue does not answer its valuation, unless the venue is empty:
// a zero principal that answers and a zero watermark retire it with nothing swept.
rule rvMvDelistAdapterRefusesAVenueThatDoesNotAnswer(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool unreadable = mvRefusesValuation(venue);
    bool holdsAPosition = mvHoldsAPosition(venue);

    _MetaVifi.delistAdapter@withrevert(e, venue);

    assert(unreadable && holdsAPosition => lastReverted, "no venue with a position leaves the list unread");
}
