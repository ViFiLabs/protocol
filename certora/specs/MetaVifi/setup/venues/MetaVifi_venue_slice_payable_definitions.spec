// The contract aliases, methods entries and helpers of the venue slice's payable scene, which its spec imports.

// The venue slice with two capacity stand-ins listed: each refuses exactly an ask above what it can pay; no core.
using AycVenueStandInCapacity as _AycVenueCapA;
using AycVenueStandInCapacityB as _AycVenueCapB;

methods {
    function _AycVenueCapA.token() external returns (address) envfree;
    function _AycVenueCapA.stateCount() external returns (uint256) envfree;
    function _AycVenueCapA.valuationAt(uint256) external returns (uint256) envfree;
    function _AycVenueCapA.withdrawableAt(uint256) external returns (uint256) envfree;
    function _AycVenueCapA.payableAt(uint256) external returns (uint256) envfree;
    function _AycVenueCapA.refusesValuationAt(uint256) external returns (bool) envfree;
    function _AycVenueCapA.refusesWithdrawableAt(uint256) external returns (bool) envfree;
    function _AycVenueCapA.refusesPrincipalAt(uint256) external returns (bool) envfree;
    function _AycVenueCapA.withdrawCalls() external returns (uint256) envfree;
    function _AycVenueCapA.lastAsked() external returns (uint256) envfree;

    function _AycVenueCapB.token() external returns (address) envfree;
    function _AycVenueCapB.stateCount() external returns (uint256) envfree;
    function _AycVenueCapB.valuationAt(uint256) external returns (uint256) envfree;
    function _AycVenueCapB.withdrawableAt(uint256) external returns (uint256) envfree;
    function _AycVenueCapB.payableAt(uint256) external returns (uint256) envfree;
    function _AycVenueCapB.refusesValuationAt(uint256) external returns (bool) envfree;
    function _AycVenueCapB.refusesWithdrawableAt(uint256) external returns (bool) envfree;
    function _AycVenueCapB.refusesPrincipalAt(uint256) external returns (bool) envfree;
    function _AycVenueCapB.withdrawCalls() external returns (uint256) envfree;
    function _AycVenueCapB.lastAsked() external returns (uint256) envfree;
}

// The venue slice's setup, then the two capacity venues bound as the shared ones are: their own contracts, the USDC.
function setupMvVenueSlicePayable(env e) {
    setupMvVenueSlice(e);
    address token = _WaterfallMark.usdcToken();
    require(_AycVenueCapA != _AycVenueCapB && !AYC_VENUE_STAND_IN(_AycVenueCapA) && !AYC_VENUE_STAND_IN(_AycVenueCapB)
        && _AycVenueCapA != _WaterfallMark && _AycVenueCapB != _WaterfallMark && _AycVenueCapA != token
        && _AycVenueCapB != token && _AycVenueCapA != 0 && _AycVenueCapB != 0,
        "SCOPE: the two capacity venues are deployed contracts of their own, neither the core nor its USDC");
    require(_AycVenueCapA.token() == token && _AycVenueCapB.token() == token,
        "TRUSTED: a listed venue moves its reported USDC, which listAdapter checks is the core's (AycLib.listAdapter)");
}

// Venue calls dispatch only to the stand-ins: the registry lists the two capacity venues, A first.
function mvVenueSliceListsTheTwoCapacityVenues() returns bool {
    return _WaterfallMark.venueCount() == 2 && _WaterfallMark.venueAt(0) == _AycVenueCapA
        && _WaterfallMark.venueAt(1) == _AycVenueCapB;
}

// The idle USDC plus what fund can draw from the two venues, each at most its payable and its value, covers the payout.
definition MV_IDLE_AND_VENUES_COVER_THE_PAYOUT(mathint cover, mathint amount) returns bool = cover >= amount;
