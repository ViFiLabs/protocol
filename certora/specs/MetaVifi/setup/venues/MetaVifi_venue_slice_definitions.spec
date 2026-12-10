// The contract alias, methods entries and helper functions of the MetaVifi venue slice spec, which imports this file.

import "MetaVifi_ayc_fund_dispatch_ledger.spec";

// Own scene over the real WaterfallLib.markYield and AycLib.fund, two venue stand-ins reached by dispatch; no core.
// UNSAFE: optimistic loop_iter 3 drops a registry past three currencies or three venues.
// UNSAFE: a venue that answers fewer than 32 bytes is out of scene.
// UNSAFE: a venue that burns its own gas is out of scene.
using WaterfallLibMarkHarness as _WaterfallMark;

methods {
    function _WaterfallMark.markYield(uint256, uint256) external returns (uint256, uint256, uint256);
    function _WaterfallMark.fund(uint256) external returns (uint256);
    function _WaterfallMark.usdcToken() external returns (address) envfree;
    function _WaterfallMark.currencyCount() external returns (uint256) envfree;
    function _WaterfallMark.currencyAt(uint256) external returns (bytes32) envfree;
    function _WaterfallMark.venueCount() external returns (uint256) envfree;
    function _WaterfallMark.venueAt(uint256) external returns (address) envfree;
    function _WaterfallMark.watermarkOf(address) external returns (uint256) envfree;
}

function setupMvVenueSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _WaterfallMark.usdcToken();
    setupAycVenues(_WaterfallMark, token);
    require(token != _WaterfallMark, "SCOPE: USDC is a token of its own, not the core");
    // The USDC's address is free apart from the scene's other contracts; the stub sits there for fund's reads.
    require(token == _AycUsdcStub, "SAFE: the USDC sits at its balance stub");
}

// Venue calls dispatch only to the stand-ins: any other listed venue runs no code.
function mvVenueSliceListsTheTwoStandIns() returns bool {
    return _WaterfallMark.venueCount() == 2 && _WaterfallMark.venueAt(0) == _AycVenueA
        && _WaterfallMark.venueAt(1) == _AycVenueB;
}

// The ids in the first three registry slots are distinct.
function mvVenueSliceIdsDistinct() returns bool {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    return n < 2 || (c0 != c1 && (n < 3 || (c0 != c2 && c1 != c2)));
}

// The state a stand-in's views answer at after one move, as its unchecked counter steps.
function mvVenueNextState(uint256 s) returns uint256 {
    return s == max_uint256 ? 0 : require_uint256(s + 1);
}
