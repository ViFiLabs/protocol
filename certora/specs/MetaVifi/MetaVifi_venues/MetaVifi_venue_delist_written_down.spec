// Whether a venue written down to zero value can leave the list while it still holds a basis. Own file: by topic only.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reachability ---

// MV-RC-226: a venue that answers zero value, its watermark written down to zero and its basis kept, can be delisted.
// NOTE: A venue closed for withdrawals that reads zero retires with its basis (AycLib.delistAdapter, the closed flag left
// free here); the rule below reaches the same call with no basis.
rule rcMvAVenueWrittenDownToZeroWithItsBasisCanBeDelisted(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    uint256 s = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesValuationAt(s) && _AycVenueA.valuationAt(s) == 0,
        "SCOPE: venue A answers a zero value, its position worth nothing");
    require(ghostMvAycMarked256[_AycVenueA] == 0, "SCOPE: a mark wrote venue A's watermark down to zero");
    require(!_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) > 0,
        "SCOPE: venue A still reports the basis of its deposits");

    _MetaVifi.delistAdapter(e, _AycVenueA);

    satisfy(true, "a written-down venue with its basis leaves the list");
}

// MV-RC-227: a venue that answers zero value, with a zero watermark and no basis, can be delisted.
rule rcMvAVenueWrittenDownToZeroWithNoBasisCanBeDelisted(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    uint256 s = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesValuationAt(s) && _AycVenueA.valuationAt(s) == 0,
        "SCOPE: venue A answers a zero value, its position worth nothing");
    require(ghostMvAycMarked256[_AycVenueA] == 0, "SCOPE: a mark wrote venue A's watermark down to zero");
    require(!_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) == 0,
        "SCOPE: venue A reports no basis");

    _MetaVifi.delistAdapter(e, _AycVenueA);

    satisfy(true, "a written-down venue with no basis leaves the list");
}
