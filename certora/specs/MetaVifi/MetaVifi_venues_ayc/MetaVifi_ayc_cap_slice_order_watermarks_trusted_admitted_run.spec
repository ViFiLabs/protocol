// Entry file for the trusted-read order rules over the AYC cap order slice's admitted start. Own file: that premise.

import "MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_raise_pro_rata_reach_admitted_definitions.spec";

// The slice's setup word for word, then the scene's start, so no counterexample or witness starts from a venue
// listAdapter refuses.
override function setupMvAycCapOrderSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _AycOrder.usdcTokenOf();
    setupAycVenues(_AycOrder, token);
    require(token != _AycOrder, "SCOPE: USDC is a token of its own, not the core");
    requireAycOrderAdmittedStart(e);
}

// NOTE: The rules as written, over the setup above.
use rule utMvARaiseOverTwoTrustedVenuesLowersEachWatermarkWithinOneUnitGivenTheShareBound;
use rule utMvARaiseOverAnEmptyUntrustedAndATrustedVenueLowersEachWatermarkWithinOneUnit;
use rule utMvARaiseOverTwoEmptyUntrustedVenuesLowersEachWatermarkWithinOneUnit;
use rule utMvARaiseSkipsANonEmptyUntrustedVenueAndLowersTheOtherAlikeInEitherOrder;
use rule rcMvARaiseCanLowerDifferentWatermarksForTwoOrdersThroughAnEmptyVenue;
