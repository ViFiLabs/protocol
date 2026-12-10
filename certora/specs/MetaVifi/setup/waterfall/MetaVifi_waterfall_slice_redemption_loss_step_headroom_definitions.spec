// The methods entries of the waterfall slice's loss step headroom spec, which imports this file.

import "MetaVifi_waterfall_slice_redemption_loss_step_definitions.spec";

methods {
    function _WaterfallMark.currencyCount() external returns (uint256) envfree;
    function _WaterfallMark.currencyAt(uint256) external returns (bytes32) envfree;
}
