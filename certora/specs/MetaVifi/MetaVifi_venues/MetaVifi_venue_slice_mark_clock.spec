// A mark stamps a silent venue's freeze clock once. Own file: its own definitions of the freeze clock.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_clock_definitions.spec";

// MV-UT-143: a mark stamps a silent venue's freeze clock once and returns its venues' watermark rise as its gain.
rule utMvAMarkStampsASilentVenuesClockAndReturnsTheWatermarksRise(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    bool oneCurrency = _WaterfallMark.currencyCount() == 1;
    uint256 stateA = _AycVenueA.stateCount();
    bool firstSilent = _AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesPriceUpdatedAtAt(stateA);
    mathint clockBefore = ghostMvVenueSliceSilentSince256[_AycVenueA];
    mathint markABefore = _WaterfallMark.watermarkOf(_AycVenueA);
    mathint markBBefore = _WaterfallMark.watermarkOf(_AycVenueB);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    mathint clockAfter = ghostMvVenueSliceSilentSince256[_AycVenueA];
    mathint markAAfter = _WaterfallMark.watermarkOf(_AycVenueA);
    mathint markBAfter = _WaterfallMark.watermarkOf(_AycVenueB);
    mathint riseA = markAAfter > markABefore ? markAAfter - markABefore : 0;
    mathint riseB = markBAfter > markBBefore ? markBAfter - markBBefore : 0;

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && firstSilent => clockAfter == (clockBefore == 0 ? e.block.timestamp : clockBefore),
        "a mark stamps a silent venue's clock once and keeps it");
    assert(twoStandIns && oneCurrency => y == riseA + riseB, "the gain returned is the watermarks' rise");
}
