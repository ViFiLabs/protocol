// Entry file for the payable venues' rules, the paid-out gain bounded. Own file: each run verifies one entry file.

import "MetaVifi_venue_slice_payable_fund.spec";

// The two capacity venues' setup for the re-runs below, the base body with the fixed registry's paid-out gain bounded
// as token amounts are.
override function setupMvVenueSlicePayable(env e) {
    setupMvVenueSlice(e);
    address token = _WaterfallMark.usdcToken();
    require(_AycVenueCapA != _AycVenueCapB && !AYC_VENUE_STAND_IN(_AycVenueCapA) && !AYC_VENUE_STAND_IN(_AycVenueCapB)
        && _AycVenueCapA != _WaterfallMark && _AycVenueCapB != _WaterfallMark && _AycVenueCapA != token
        && _AycVenueCapB != token && _AycVenueCapA != 0 && _AycVenueCapB != 0,
        "SCOPE: the two capacity venues are deployed contracts of their own, neither the core nor its USDC");
    require(_AycVenueCapA.token() == token && _AycVenueCapB.token() == token,
        "TRUSTED: a listed venue moves its reported USDC, which listAdapter checks is the core's (AycLib.listAdapter)");
    require(_WaterfallMark.pendingGainOf(e) <= max_uint128,
        "SAFE: the paid-out gain sums USDC that left the venues, far below the 2^128 token amounts are held to");
}

// Runs the payout's refusal reach as written over the setup above.
use rule rcMvAPayoutCanRefuseWhileTheVenuesCanPayIt;
