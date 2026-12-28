// Entry file for a funding call that records new funding and reserves as much, from one start. Own file: that start.

import "VifiUSDC_LinkedMetaVifi_properties_families.spec";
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

// NOTE: The rule as written, over the setup above, at fund alone; properties_families.conf takes it from any start at
// every function.
use rule hlUmACallThatRecordsFundingReservesExactlyThatMuch;

// NOTE: The rule as written, over the setup above; properties_families.conf takes it from any start.
use rule rcUmAFundingCallCanRecordNewFundingItReserves;
