// Funding, pricing, deposits, mints add manager fees only if the settling epoch is unpriced or paid in full. Own file: its own definitions.

import "VifiUSDC_LinkedMetaVifi_properties.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_settlement_fees_definitions.spec";

// The manager fee against the settlement epoch at each vault door that books it: after the call, a purse that rose
// leaves the settlement epoch unpriced or paid in full.

// SAFE: the rule and its door read the venues' value in one state
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostUmFeesVenueValue128;
}

// --- high_level ---

// UM-HL-08: funding adds no manager fees if it leaves the settlement epoch priced but underfunded.
rule hlUmFundBooksFeesOnlyOnceTheSettlementEpochIsFunded(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.fund(e);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    assert(ghostMvTU256 > purseBefore => !ghostVuEpochFulfilled[settlement]
        || ghostVuEpochPaid256[settlement] == ghostVuEpochObligation256[settlement],
        "a manager fee is booked only from float no priced epoch still needs");
}

// UM-HL-09: epoch pricing adds no manager fees if it leaves the settlement epoch priced but underfunded.
rule hlUmFulfillEpochBooksFeesOnlyOnceTheSettlementEpochIsFunded(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.fulfillEpoch(e);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    assert(ghostMvTU256 > purseBefore => !ghostVuEpochFulfilled[settlement]
        || ghostVuEpochPaid256[settlement] == ghostVuEpochObligation256[settlement],
        "a manager fee is booked only from float no priced epoch still needs");
}

// UM-HL-10: a deposit adds no manager fees if it leaves the settlement epoch priced but underfunded.
rule hlUmDepositBooksFeesOnlyOnceTheSettlementEpochIsFunded(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.deposit(e, assets, receiver);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    assert(ghostMvTU256 > purseBefore => !ghostVuEpochFulfilled[settlement]
        || ghostVuEpochPaid256[settlement] == ghostVuEpochObligation256[settlement],
        "a manager fee is booked only from float no priced epoch still needs");
}

// UM-HL-11: a mint adds no manager fees if it leaves the settlement epoch priced but underfunded.
rule hlUmMintBooksFeesOnlyOnceTheSettlementEpochIsFunded(env e, uint256 shares, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.mint(e, shares, receiver);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    assert(ghostMvTU256 > purseBefore => !ghostVuEpochFulfilled[settlement]
        || ghostVuEpochPaid256[settlement] == ghostVuEpochObligation256[settlement],
        "a manager fee is booked only from float no priced epoch still needs");
}
