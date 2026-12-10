// The alias and methods entries of the MetaVifi waterfall slice redemption spec, which imports this file.

import "MetaVifi_waterfall_slice_tokens.spec";
import "MetaVifi_waterfall_slice_venues.spec";

// Own scene over the real WaterfallLib.markYield on a subclass of the slice harness with two token reads; no core.
// UNSAFE: optimistic loop_iter 3 drops a registry past three currencies or three venues.
using WaterfallLibMarkRedemptionHarness as _WaterfallMark;

methods {
    function _WaterfallMark.markYield(uint256, uint256) external returns (uint256, uint256, uint256);
    function _WaterfallMark.escrowOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.isTerminated(bytes32) external returns (bool) envfree;
    function _WaterfallMark.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _WaterfallMark.fiatTokenOf(bytes32) external returns (address) envfree;
}
