// A delisting is refused while the venue holds value or a watermark it cannot retire with. Own file: its rounding
// reserve hooks.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// The registry's rounding reserve, as the delisting reads it (AycLib.delistAdapter); the harness has no getter.
persistent ghost uint256 ghostMvDelistRoundingReserve;

hook Sload uint256 val _MetaVifi.ayc.roundingReserve {
    require(ghostMvDelistRoundingReserve == val, "SAFE: binds the read to the registry's rounding reserve");
}

hook Sstore _MetaVifi.ayc.roundingReserve uint256 val {
    ghostMvDelistRoundingReserve = val;
}

// Whether a stand-in venue answers a live value at its current state.
function mvAnswersLiveValue(address venue) returns bool {
    if (venue == _AycVenueA) {
        uint256 s = _AycVenueA.stateCount();
        return !_AycVenueA.refusesValuationAt(s) && _AycVenueA.valuationAt(s) != 0;
    }
    if (venue == _AycVenueB) {
        uint256 t = _AycVenueB.stateCount();
        return !_AycVenueB.refusesValuationAt(t) && _AycVenueB.valuationAt(t) != 0;
    }
    return false;
}

// Whether a stand-in venue reports a principal at its current state.
function mvReportsPrincipal(address venue) returns bool {
    if (venue == _AycVenueA) {
        return _AycVenueA.principalAt(_AycVenueA.stateCount()) != 0;
    }
    if (venue == _AycVenueB) {
        return _AycVenueB.principalAt(_AycVenueB.stateCount()) != 0;
    }
    return false;
}

// MV-RV-135: a delisting is refused while the venue reports a live value, or a principal it cannot retire with.
// NOTE: A venue leaves with its principal, and is retired, only when it reads zero, is closed and its watermark is
// within the rounding reserve (AycLib.delistAdapter).
rule rvMvDelistAdapterRefusesAVenueHoldingValue(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool live = mvAnswersLiveValue(venue);
    bool basis = mvReportsPrincipal(venue);
    bool retirable = ghostMvAycClosed[venue] && ghostMvAycMarked256[venue] <= ghostMvDelistRoundingReserve;

    _MetaVifi.delistAdapter@withrevert(e, venue);
    bool reverted = lastReverted;

    assert(live || (basis && !retirable) => reverted, "no venue leaves the list with value it cannot retire with");
}

// MV-RV-74: a delisting is refused while the venue carries a watermark it cannot retire with.
// NOTE: A venue leaves with its watermark, and is retired, only when it reads zero, reports a principal, is closed and
// the watermark is within the rounding reserve (AycLib.delistAdapter).
rule rvMvDelistAdapterRefusesAVenueWithAWatermark(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool marked = ghostMvAycMarked256[venue] != 0;
    bool retirable = mvReportsPrincipal(venue) && ghostMvAycClosed[venue]
        && ghostMvAycMarked256[venue] <= ghostMvDelistRoundingReserve;

    _MetaVifi.delistAdapter@withrevert(e, venue);
    bool reverted = lastReverted;

    assert(marked && !retirable => reverted, "no venue leaves with a watermark it cannot retire with");
}
