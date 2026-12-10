// The fixed venue slice's setup and reads, where its twins and their re-run start.

import "MetaVifi_venue_slice_mark_backing_point_definitions.spec";

methods {
    function _WaterfallMark.pendingGainOf() external returns (uint256) envfree;
}

// The venue slice's setup with the fixed registry's paid-out gain bounded as the suite bounds token amounts.
function setupMvVenueSliceFixed(env e) {
    setupMvVenueSlice(e);
    require(_WaterfallMark.pendingGainOf() <= max_uint128,
        "SAFE: the paid-out gain sums USDC that left the venues, far below the 2^128 token amounts are held to");
}

// A stand-in whose principal read answers zero at a state: the fixed library then counts the venue at zero.
definition MV_VENUE_A_ZERO_PRINCIPAL(uint256 s) returns bool =
    !_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) == 0;

definition MV_VENUE_B_ZERO_PRINCIPAL(uint256 s) returns bool =
    !_AycVenueB.refusesPrincipalAt(s) && _AycVenueB.principalAt(s) == 0;
