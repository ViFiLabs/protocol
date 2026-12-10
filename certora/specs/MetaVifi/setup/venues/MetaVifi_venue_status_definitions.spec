// The contract alias, methods entries and helper functions of the MetaVifi venue status spec, which imports this file.

import "MetaVifi_ayc_fund_dispatch.spec";

// Own scene over the real AycLib.status and AycLib.read, two venue stand-ins reached by dispatch; no core, no USDC
// moves. A rule lists the two stand-ins, so the venue loop runs twice, inside every conf's loop bound.
using AycStatusHarness as _AycStatus;

methods {
    function _AycStatus.status() external returns (uint256, address[], uint256);
    function _AycStatus.readOf(address) external returns (uint256, bool);
    function _AycStatus.venueCount() external returns (uint256) envfree;
    function _AycStatus.venueAt(uint256) external returns (address) envfree;
    function _AycStatus.freezeWindowOf(address) external returns (uint256) envfree;
    function _AycStatus.silentSinceOf(address) external returns (uint256) envfree;
}

function setupMvVenueStatus(env e) {
    setupEnv(e);
    setupAycVenues(_AycStatus, _AycVenueA.token());
}

// Venue calls dispatch only to the stand-ins: any other listed venue runs no code.
function mvVenueStatusListsTheTwoStandIns() returns bool {
    return _AycStatus.venueCount() == 2 && _AycStatus.venueAt(0) == _AycVenueA && _AycStatus.venueAt(1) == _AycVenueB;
}
