// The free reads and the counters of the MetaVifi waterfall slice step order credit spec, which imports this file.

import "MetaVifi_waterfall_slice_step_order_definitions.spec";

methods {
    // SAFE: a free allowance covers every value the real one takes, so the gain split is any gain
    function AycLib.gainAllowance(address, uint256, uint256, uint256, uint256) internal returns (uint256) => NONDET;

    // SAFE: a free total of the books covers every real one; the rule reads what the split returns
    function WaterfallLibBranchCopy._booked(
        mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256, uint256
    ) internal returns (uint256) => NONDET;
}

// The gain one step splits, the escrows it split by so far and the shares it gave so far.
ghost mathint ghostWfSplitGain;
ghost mathint ghostWfSplitEscrows;
ghost mathint ghostWfSplitShares;

// Before the step nothing is split.
function setupMvSplitCounters() {
    require(ghostWfSplitGain == 0 && ghostWfSplitEscrows == 0 && ghostWfSplitShares == 0,
        "SAFE: counters of this file, no contract reads them");
}
