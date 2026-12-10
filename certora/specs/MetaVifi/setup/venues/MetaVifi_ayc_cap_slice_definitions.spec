// The contract alias, methods entries and helper functions of the MetaVifi AYC cap slice spec, which imports this file.

import "MetaVifi_ayc_fund_dispatch.spec";

// Own scene over the real AycLib.stepAdapterCap and AycLib.readState, two venue stand-ins reached by dispatch; no core.
// UNSAFE: optimistic loop_iter 3 drops a registry past three venues.
// UNSAFE: a venue that answers fewer than 32 bytes is out of scene.
using AycLibCapHarness as _AycSlice;

methods {
    function _AycSlice.stepAdapterCap(address, uint256) external;
    function _AycSlice.aumOf() external returns (uint256);
    function _AycSlice.readStateOf(address) external returns (uint256, DataTypes.VenueState, uint256);
    function _AycSlice.exposureCapOf(address) external returns (uint256) envfree;
    function _AycSlice.markedOf(address) external returns (uint256) envfree;
    function _AycSlice.rampStepBps() external returns (uint256) envfree;
    function _AycSlice.rampCeilingBps() external returns (uint256) envfree;
    function _AycSlice.venueCount() external returns (uint256) envfree;
    function _AycSlice.venueAt(uint256) external returns (address) envfree;
    function _AycSlice.usdcTokenOf() external returns (address) envfree;
}

function setupMvAycCapSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _AycSlice.usdcTokenOf();
    setupAycVenues(_AycSlice, token);
    require(token != _AycSlice, "SCOPE: USDC is a token of its own, not the core");
}

// Venue calls dispatch only to the stand-ins: any other listed venue runs no code.
function mvAycCapSliceListsTheTwoStandIns() returns bool {
    return _AycSlice.venueCount() == 2 && _AycSlice.venueAt(0) == _AycVenueA && _AycSlice.venueAt(1) == _AycVenueB;
}
