// Entry file for a funding call that reserves cash and books a waiting fee, from one start. Own file: that start.

import "VifiUSDC_LinkedMetaVifi_properties_settlement_fees.spec";
import "VifiUSDC_LinkedMetaVifi_properties_settlement_fees_reach.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_hub_start_definitions.spec";

// AycLib.value adds up the listed venues, and the start below lists none.
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return 0;
}

// The scene's valid-state setup word for word, then epoch 1 priced while NGN's hub held most of the float.
override function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
    umPinTheHubStart(e);
}

// NOTE: The three rules as written, over the setup above; properties.conf takes them from any start.
use rule hlUmFundReservesExactlyWhatTheEpochsRecordPaid;
use rule hlUmFundBooksIntoThePurseExactlyTheFeesItClears;
use rule rcUmFundingReachesTheCoresReservation;

// NOTE: The rule as written, over the setup above; properties_settlement_fees.conf takes it from any start.
use rule hlUmFundBooksFeesOnlyOnceTheSettlementEpochIsFunded;

// NOTE: The rule as written, over the setup above; properties_settlement_fees_reach.conf takes it from any start.
use rule rcUmFundingCanBookAQueuedFeeIntoThePurseAtTheFeeRowsStart;
