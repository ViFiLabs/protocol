// Entry file for a silent second venue whose principal reads zero, from one start. Own file: that start.

import "MetaVifi_venue_slice_fixed_silent_second_watermark.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_two_venues_point_definitions.spec";

// The fixed slice's setup word for word, then two listed venues, the second emptied and refusing its value read.
override function setupMvVenueSliceFixed(env e) {
    setupMvVenueSlice(e);
    require(_WaterfallMark.pendingGainOf() <= max_uint128,
        "SAFE: the paid-out gain sums USDC that left the venues, far below the 2^128 token amounts are held to");
    mvTwoVenuesAsListed(e);
    mvTwoVenuesBooks();
    mvTwoVenuesFirstAnswers(e);
    mvTwoVenuesSecondIsSilentAndEmptied();
}

// The second venue before the mark. A payout that took all of it lowered its watermark by the value taken, so what the
// venue had lost since its last mark, 1,000 USDC here, is still on the watermark (AycLib._settlePull).
function mvTwoVenuesSecondIsSilentAndEmptied() {
    uint256 s = _AycVenueB.stateCount();
    require(_WaterfallMark.watermarkOf(_AycVenueB) == 1000000000,
        "SCOPE: the second venue still marked at 1,000 USDC, a loss no mark has booked");
    require(_AycVenueB.refusesValuationAt(s),
        "SCOPE: the second venue refuses its value read, so the mark finds it silent");
    require(!_AycVenueB.refusesPrincipalAt(s) && _AycVenueB.principalAt(s) == 0,
        "SCOPE: the second venue answers its principal read with zero, as a payout of all its value leaves it");
    require(currentContract.ayc.silentSince[_AycVenueA] == 0 && currentContract.ayc.silentSince[_AycVenueB] == 0,
        "SCOPE: no earlier mark found either venue silent");
}

// NOTE: The rule as written, over the setup above, which meets its second assert's case; its own run file takes any
// start.
// NOTE: The example's float, vault claim and last-mark times are free, so the start may not be real in those.
// NOTE: The mark's second read of the second venue's principal is free here; the code would answer zero again.
use rule hlMvTheMarkKeepsASilentSecondVenuesWatermarkUnlessItsPrincipalReadsZero;
