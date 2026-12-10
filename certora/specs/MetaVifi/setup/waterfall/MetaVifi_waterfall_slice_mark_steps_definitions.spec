// The alias, methods entries and helper functions of the MetaVifi waterfall slice mark steps spec.

import "MetaVifi_waterfall_slice_tokens.spec";

// Own scene over byte-equal copies of markYield's two per-venue branch helpers, one entry each; no core setup.
// UNSAFE: optimistic loop_iter 3 drops a registry past three currencies or three venues.
using WaterfallLibMarkBranchHarness as _WaterfallMark;

methods {
    function _WaterfallMark.markGainStep(address, uint256, uint256, uint256, uint256)
        external returns (uint256, uint256);
    function _WaterfallMark.markLossStep(address, uint256, uint256, uint256, uint256)
        external returns (uint256, uint256);
    function _WaterfallMark.hubOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.rentOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.escrowOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.currencyCount() external returns (uint256) envfree;
    function _WaterfallMark.currencyAt(uint256) external returns (bytes32) envfree;
    function _WaterfallMark.venueCount() external returns (uint256) envfree;
    function _WaterfallMark.venueAt(uint256) external returns (address) envfree;
    function _WaterfallMark.watermarkOf(address) external returns (uint256) envfree;
}

// One currency's books as the mark's backing test counts them: escrow, hub and both fee shares.
function mvWaterfallBooksOf(bytes32 id) returns mathint {
    return _WaterfallMark.escrowOf(id) + _WaterfallMark.hubOf(id) + _WaterfallMark.vaultFeeOf(id)
        + _WaterfallMark.rentOf(id);
}

// The float plus the books of each distinct id in the first three registry slots, each id counted once.
function mvWaterfallBooks(uint256 aU) returns mathint {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    // CVL forbids assigning a variable after it was read: one term per slot, then the sum.
    mathint b0 = n > 0 ? mvWaterfallBooksOf(c0) : 0;
    mathint b1 = (n > 1 && c1 != c0) ? mvWaterfallBooksOf(c1) : 0;
    mathint b2 = (n > 2 && c2 != c0 && c2 != c1) ? mvWaterfallBooksOf(c2) : 0;
    return aU + b0 + b1 + b2;
}

// The watermarks of each distinct venue in the first three slots of the venue list, each venue counted once.
function mvWaterfallWatermarks() returns mathint {
    uint256 m = _WaterfallMark.venueCount();
    address v0 = _WaterfallMark.venueAt(0);
    address v1 = _WaterfallMark.venueAt(1);
    address v2 = _WaterfallMark.venueAt(2);
    mathint w0 = m > 0 ? _WaterfallMark.watermarkOf(v0) : 0;
    mathint w1 = (m > 1 && v1 != v0) ? _WaterfallMark.watermarkOf(v1) : 0;
    mathint w2 = (m > 2 && v2 != v0 && v2 != v1) ? _WaterfallMark.watermarkOf(v2) : 0;
    return w0 + w1 + w2;
}

// A venue markYield's loop marks under loop_iter 3: one of the first three slots of the venue list.
definition MV_MARKED_VENUE(address v) returns bool =
    (_WaterfallMark.venueCount() > 0 && v == _WaterfallMark.venueAt(0))
    || (_WaterfallMark.venueCount() > 1 && v == _WaterfallMark.venueAt(1))
    || (_WaterfallMark.venueCount() > 2 && v == _WaterfallMark.venueAt(2));
