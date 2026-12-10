// The contract alias and methods entries of the MetaVifi waterfall slice spec, which imports this file.

import "MetaVifi_waterfall_slice_tokens.spec";
import "MetaVifi_waterfall_slice_venues.spec";

// Own scene over the real WaterfallLib.markYield, which the core's floors summarise; no core, so no core setup.
// UNSAFE: optimistic loop_iter 3 drops a registry past three currencies or three venues.
using WaterfallLibMarkHarness as _WaterfallMark;

methods {
    function _WaterfallMark.markYield(uint256, uint256) external returns (uint256, uint256, uint256);
    function _WaterfallMark.hubOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.rentOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.escrowOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.isTerminated(bytes32) external returns (bool) envfree;
    function _WaterfallMark.currencyCount() external returns (uint256) envfree;
    function _WaterfallMark.currencyAt(uint256) external returns (bytes32) envfree;
}
