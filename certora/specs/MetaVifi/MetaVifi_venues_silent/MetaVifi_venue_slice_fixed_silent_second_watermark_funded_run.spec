// Entry file for a silent second venue whose principal reads above zero, from one start. Own file: that start.

import "MetaVifi_venue_slice_fixed_silent_second_watermark.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_two_venues_point_definitions.spec";

// The fixed slice's setup word for word, then two listed venues, the second refusing its value read.
override function setupMvVenueSliceFixed(env e) {
    setupMvVenueSlice(e);
    require(_WaterfallMark.pendingGainOf() <= max_uint128,
        "SAFE: the paid-out gain sums USDC that left the venues, far below the 2^128 token amounts are held to");
    mvTwoVenuesAsListed(e);
    mvTwoVenuesBooks();
    mvTwoVenuesFirstAnswers(e);
    mvTwoVenuesSecondIsSilentAndFunded();
}

// The second venue before the mark: marked, silent for the first time, and with its principal still in it.
function mvTwoVenuesSecondIsSilentAndFunded() {
    uint256 s = _AycVenueB.stateCount();
    require(_WaterfallMark.watermarkOf(_AycVenueB) == MV_TWO_VENUES_WATERMARK(),
        "SCOPE: the second venue last marked at 400,000 USDC");
    require(_AycVenueB.refusesValuationAt(s),
        "SCOPE: the second venue refuses its value read, so the mark finds it silent");
    require(!_AycVenueB.refusesPrincipalAt(s) && _AycVenueB.principalAt(s) == MV_TWO_VENUES_WATERMARK(),
        "SCOPE: the second venue still answers its principal read, 400,000 USDC put in");
    require(currentContract.ayc.silentSince[_AycVenueA] == 0 && currentContract.ayc.silentSince[_AycVenueB] == 0,
        "SCOPE: no earlier mark found either venue silent");
}

// NOTE: The rule as written, over the setup above, which meets its first assert's case; its own run file takes any
// start.
// NOTE: The example's float, vault claim and last-mark times are free, so the start may not be real in those.
use rule hlMvTheMarkKeepsASilentSecondVenuesWatermarkUnlessItsPrincipalReadsZero;
