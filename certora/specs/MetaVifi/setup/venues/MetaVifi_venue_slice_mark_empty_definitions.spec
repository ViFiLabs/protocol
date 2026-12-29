// Whether a venue slice stand-in reads empty, for the empty venue mark rules that import this file with the stand-ins.

import "MetaVifi_venue_slice_mark_principal_dispatch.spec";

// The first stand-in at its state: principal read answers 0, and its value is 0 when its read is trusted.
function mvVenueSliceFirstEmpty(env e) returns bool { uint256 s = _AycVenueA.stateCount();
    return !_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) == 0
        && (mvVenueSliceFirstReadsTrusted(e, s) => _AycVenueA.valuationAt(s) == 0); }

// The second stand-in at its state: the same reads on its own views.
function mvVenueSliceSecondEmpty(env e) returns bool { uint256 s = _AycVenueB.stateCount();
    mathint t = _AycVenueB.priceUpdatedAtAt(s);
    bool trusted = !_AycVenueB.refusesValuationAt(s) && !_AycVenueB.refusesPriceUpdatedAtAt(s) && t <= e.block.timestamp
        && e.block.timestamp - t <= ghostMvVenueSliceMaxAge256[_AycVenueB];
    return !_AycVenueB.refusesPrincipalAt(s) && _AycVenueB.principalAt(s) == 0
        && (trusted => _AycVenueB.valuationAt(s) == 0); }

// The read backing with an empty stand-in counted at 0, as the mark's snapshot reads it.
function mvVenueSliceBackingEmptyAtZero(env e, bool emptyA, bool emptyB) returns mathint {
    return ghostERC20Balances128[_WaterfallMark.usdcToken()][_WaterfallMark]
        + (emptyA ? 0 : mvVenueSliceTermA(e, _AycVenueA.stateCount()))
        + (emptyB ? 0 : mvVenueSliceTermB(e, _AycVenueB.stateCount()));
}
