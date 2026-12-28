// Whether a venue slice stand-in's principal reads zero, for the mark rules that import this file with the stand-ins.

import "MetaVifi_venue_slice_mark_principal_dispatch.spec";

// The second stand-in's principal read refuses or answers above zero, so the mark never reads it as empty.
function mvVenueSliceSecondHoldsPrincipal() returns bool {
    uint256 s = _AycVenueB.stateCount();
    return _AycVenueB.refusesPrincipalAt(s) || _AycVenueB.principalAt(s) != 0;
}

// Neither stand-in's principal read answers zero: the mark's empty-venue path stays shut for both.
function mvVenueSlicePrincipalsNotZero() returns bool {
    uint256 s = _AycVenueA.stateCount();
    return (_AycVenueA.refusesPrincipalAt(s) || _AycVenueA.principalAt(s) != 0) && mvVenueSliceSecondHoldsPrincipal();
}
