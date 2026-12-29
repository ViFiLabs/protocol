// Fee resets can credit a queued manager fee and add fees only if the settling epoch is unpriced or paid in full. Own file: its own definitions.

import "VifiUSDC_LinkedMetaVifi_properties.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_settlement_fees_definitions.spec";

// The manager fee against the settlement epoch at the governance door that resets the fee rates, which settles the
// queued fee as the four vault doors do: a purse that rose leaves the settlement epoch unpriced or paid in full.

// SAFE: the rule and its door read the venues' value in one state
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostUmFeesVenueValue128;
}

// --- high_level ---

// UM-HL-12: resetting fees adds no manager fees if it leaves the settlement epoch priced but underfunded.
rule hlUmSetFeesBooksFeesOnlyOnceTheSettlementEpochIsFunded(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.setFees(e, entry, exit, mgmt, perf);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    assert(ghostMvTU256 > purseBefore => !ghostVuEpochFulfilled[settlement]
        || ghostVuEpochPaid256[settlement] == ghostVuEpochObligation256[settlement],
        "a manager fee is booked only from float no priced epoch still needs");
}

// --- reachability ---

// UM-RC-10: a fee reset can credit the manager with a queued fee.
rule rcUmSetFeesCanBookAQueuedFeeIntoThePurse(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.setFees(e, entry, exit, mgmt, perf);

    satisfy(ghostMvTU256 > purseBefore, "a fee reset can move a queued manager fee into the purse");
}
