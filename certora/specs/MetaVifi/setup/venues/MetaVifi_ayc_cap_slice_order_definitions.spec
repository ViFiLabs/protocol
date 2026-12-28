// The alias, methods entries and setup of the MetaVifi AYC cap slice's order spec, which imports this file.

// Own scene over the real AycLib.lowerWatermarksForRaise and AycLib.read, two venue stand-ins by dispatch; no core.
// UNSAFE: optimistic loop_iter 3 drops a registry past three venues.
// UNSAFE: a venue that answers fewer than 32 bytes is out of scene.
using AycLibCapOrderHarness as _AycOrder;

methods {
    // SAFE: a cut reads each venue off its stand-in; every rule here lists the two stand-ins alone
    unresolved external in AycLib._ => DISPATCH [
        _.valuationInUSDC(),
        _.priceUpdatedAt(),
        _.principal()
    ] default NONDET;

    // SAFE: a rule's own read of a venue runs in the harness and lands on the same stand-in as the cut's
    unresolved external in AycLibCapOrderHarness._ => DISPATCH [
        _.valuationInUSDC(),
        _.priceUpdatedAt(),
        _.principal()
    ] default NONDET;

    function _AycOrder.lowerWatermarksForRaise(uint256) external;
    function _AycOrder.swapFirstTwoVenues() external;
    function _AycOrder.markedOf(address) external returns (uint256) envfree;
    function _AycOrder.venueCount() external returns (uint256) envfree;
    function _AycOrder.venueAt(uint256) external returns (address) envfree;
    function _AycOrder.usdcTokenOf() external returns (address) envfree;
}

// The cap slice's setup, restated for the order subclass, whose alias the cap slice's own file cannot name.
function setupMvAycCapOrderSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _AycOrder.usdcTokenOf();
    setupAycVenues(_AycOrder, token);
    require(token != _AycOrder, "SCOPE: USDC is a token of its own, not the core");
}

// Venue calls dispatch only to the stand-ins: the registry lists the two stand-ins, the first stand-in first.
function mvAycCapOrderListsTheTwoStandIns() returns bool {
    return _AycOrder.venueCount() == 2 && _AycOrder.venueAt(0) == _AycVenueA && _AycOrder.venueAt(1) == _AycVenueB;
}
