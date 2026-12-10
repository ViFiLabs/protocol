// The alias and methods entries of the MetaVifi waterfall slice redemption loss step spec, which imports this file.

import "MetaVifi_waterfall_slice_tokens.spec";

// Own scene over the byte-equal copy of markYield's loss branch, with two token reads; no core setup.
// UNSAFE: optimistic loop_iter 3 drops a registry past three currencies or three venues.
using WaterfallLibMarkBranchRedemptionHarness as _WaterfallMark;

methods {
    function _WaterfallMark.markLossStep(address, uint256, uint256, uint256, uint256) external
        returns (uint256, uint256);
    function _WaterfallMark.escrowOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.isTerminated(bytes32) external returns (bool) envfree;
    function _WaterfallMark.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _WaterfallMark.fiatTokenOf(bytes32) external returns (address) envfree;
    function _WaterfallMark.venueCount() external returns (uint256) envfree;
    function _WaterfallMark.venueAt(uint256) external returns (address) envfree;
}

// A venue markYield's loop marks under loop_iter 3: one of the first three slots of the venue list.
definition MV_MARKED_VENUE(address v) returns bool =
    (_WaterfallMark.venueCount() > 0 && v == _WaterfallMark.venueAt(0))
    || (_WaterfallMark.venueCount() > 1 && v == _WaterfallMark.venueAt(1))
    || (_WaterfallMark.venueCount() > 2 && v == _WaterfallMark.venueAt(2));
