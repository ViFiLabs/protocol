// A call adds manager fees only if the settling epoch is unpriced or paid in full; funding can add them so. Own file: its own definitions.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_settlement_fees_definitions.spec";

// The manager fee against the settlement epoch at every vault door: after the call, a purse that rose leaves the
// settlement epoch unpriced or paid in full.

// SAFE: the rule and its door read the venues' value in one state
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostUmFeesVenueValue128;
}

// --- high_level ---

// UM-HL-18: a call adds no manager fees if it leaves the settlement epoch priced but underfunded.
// NOTE: Checked over every call of the vault.
rule hlUmACallAddsManagerFeesOnlyOnceTheSettlementEpochIsFunded(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");

    mathint purseBefore = ghostMvTU256;

    f(e, args);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    assert(ghostMvTU256 > purseBefore => !ghostVuEpochFulfilled[settlement]
        || ghostVuEpochPaid256[settlement] == ghostVuEpochObligation256[settlement],
        "no call pays the manager from float a priced epoch still needs");
}

// --- reachability ---

// UM-RC-20: funding can add manager fees with the settlement epoch left unpriced or fully funded.
// NOTE: Shown with no venue listed.
rule rcUmAFundingCallCanAddManagerFeesOnceTheEpochIsFunded(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");
    require(ghostVuSettlementEpoch64 <= ghostVuEpochIndex64, "PROVED: settlementEpochNotPastTheOpenEpoch (VifiUSDC)");
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed");
    require(ghostUmFeesVenueValue128 == 0, "SAFE: with no venue listed AycLib.value returns 0");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.fund(e);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    satisfy(ghostMvTU256 > purseBefore && (!ghostVuEpochFulfilled[settlement]
        || ghostVuEpochPaid256[settlement] == ghostVuEpochObligation256[settlement]),
        "a funding call books a manager fee once the priced epoch is paid in full");
}
