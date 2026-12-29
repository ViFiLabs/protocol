// Pricing, a deposit, a mint or a funding call can credit the manager with a queued fee. Own file: its own definitions.

import "VifiUSDC_LinkedMetaVifi_properties.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_settlement_fees_reach_definitions.spec";

// Each vault door that settles the manager fee can raise the manager's purse from the fee rows' own start: the
// scene's valid state with no priced epoch past settlement.

// SCOPE: binds the venues' value to one answer for the run
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostUmFeesReachVenueValue128;
}

// --- reachability ---

// UM-RC-06: pricing an epoch can credit the manager with a queued fee.
// NOTE: Shown with no venue listed and every registered currency closed.
rule rcUmFulfillEpochCanBookAQueuedFeeIntoThePurse(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");
    require(ghostVuSettlementEpoch64 <= ghostVuEpochIndex64, "PROVED: settlementEpochNotPastTheOpenEpoch (VifiUSDC)");
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed");
    require(ghostUmFeesReachVenueValue128 == 0, "SAFE: with no venue listed AycLib.value returns 0");
    require(forall mathint i. 0 <= i && i < ghostMvCurrencyIdsLength
        => ghostMvCurrencyTerminated[ghostMvCurrencyIdsElements[i]], "SCOPE: every registered currency is closed");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.fulfillEpoch(e);

    satisfy(ghostMvTU256 > purseBefore, "pricing an epoch can move a queued manager fee into the purse");
}

// UM-RC-07: a deposit can credit the manager with a queued fee.
// NOTE: The example's start is not real: the entry fee is 9,375 bps, where the cap is 100, and the settlement epoch is
// past the open one. The venues' value 0 and the keeper's mark are what the code gives with no venue listed.
rule rcUmDepositCanBookAQueuedFeeIntoThePurse(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.deposit(e, assets, receiver);

    satisfy(ghostMvTU256 > purseBefore, "a deposit can move a queued manager fee into the purse");
}

// UM-RC-08: a mint can credit the manager with a queued fee.
// NOTE: Shown with no venue listed and every registered currency closed.
rule rcUmMintCanBookAQueuedFeeIntoThePurse(env e, uint256 shares, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");
    require(ghostVuSettlementEpoch64 <= ghostVuEpochIndex64, "PROVED: settlementEpochNotPastTheOpenEpoch (VifiUSDC)");
    require(ghostVuEntryFeeBps16 <= MAX_ENTRY_FEE_BPS_VU_CVL(), "PROVED: entryFeeWithinCap (VifiUSDC)");
    require(ghostVuEpochLength64 >= MIN_EPOCH_PARAM_VU_CVL(), "PROVED: epochLengthAtLeastMinimum (VifiUSDC)");
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed");
    require(ghostUmFeesReachVenueValue128 == 0, "SAFE: with no venue listed AycLib.value returns 0");
    require(forall mathint i. 0 <= i && i < ghostMvCurrencyIdsLength
        => ghostMvCurrencyTerminated[ghostMvCurrencyIdsElements[i]], "SCOPE: every registered currency is closed");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.mint(e, shares, receiver);

    satisfy(ghostMvTU256 > purseBefore, "a mint can move a queued manager fee into the purse");
}

// UM-RC-09: from a valid state, a funding call can credit the manager with a queued fee.
// NOTE: Shown with no venue listed.
rule rcUmFundingCanBookAQueuedFeeIntoThePurseAtTheFeeRowsStart(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64,
        "PROVED: pricedEpochIsNotPastSettlement (VifiUSDC)");
    require(ghostVuSettlementEpoch64 <= ghostVuEpochIndex64, "PROVED: settlementEpochNotPastTheOpenEpoch (VifiUSDC)");
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed");
    require(ghostUmFeesReachVenueValue128 == 0, "SAFE: with no venue listed AycLib.value returns 0");

    mathint purseBefore = ghostMvTU256;

    _VifiUSDC.fund(e);

    satisfy(ghostMvTU256 > purseBefore, "funding can move a queued manager fee into the purse");
}
