// Entry file for a payout that books part of a pull as pending gain, venues as admitted. Own file: that premise.

import "MetaVifi_venue_slice_fund_watermark_fixed_open_reach.spec";
import "../setup/venues/MetaVifi_venue_slice_pull_gain_admitted_definitions.spec";

// The slice's setup word for word, then both stand-ins off the precompiles, their rows and the venue list as
// AycLib's writers leave them, so no witness starts from a venue no deployment lists.
override function setupMvVenueSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _WaterfallMark.usdcToken();
    setupAycVenues(_WaterfallMark, token);
    require(token != _WaterfallMark, "SCOPE: USDC is a token of its own, not the core");
    // The USDC's address is free apart from the scene's other contracts; the stub sits there for fund's reads.
    require(token == _AycUsdcStub, "SAFE: the USDC sits at its balance stub");
    requireWfMarkVenueOffPrecompiles(_AycVenueA);
    requireWfMarkVenueOffPrecompiles(_AycVenueB);
    requireWfMarkVenueAsAdmitted(e, _AycVenueA);
    requireWfMarkVenueAsAdmitted(e, _AycVenueB);
    requireWfMarkRoundingAsKept();
    if (mvVenueSliceListsTheTwoStandIns()) {
        requireWfMarkTwoOnTheList(_AycVenueA, _AycVenueB);
    }
}

// NOTE: The rule as written, over the setup above.
use rule rcMvAPayoutCanBookAnOpenVenuesPullWithPartInThePendingGain;
