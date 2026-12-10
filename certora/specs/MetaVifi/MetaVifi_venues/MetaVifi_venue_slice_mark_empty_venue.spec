// A covered mark clears the watermark of a venue whose principal reads zero. Own file: its own conf and killer.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_backing_definitions.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_empty_definitions.spec";

// --- unit_tests ---

// MV-UT-233: a covered mark clears the watermark of every venue whose principal and value read zero.
// NOTE: Covered: the read backing, each empty venue counted at zero, covers aU, tU and all escrow.
rule utMvACoveredMarkClearsTheWatermarkOfAnEmptyVenue(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    bool idsDistinct = mvVenueSliceIdsDistinct();
    bool emptyA = mvVenueSliceFirstEmpty(e);
    bool emptyB = mvVenueSliceSecondEmpty(e);
    uint256 n = _WaterfallMark.currencyCount();
    mathint books = (n > 0 ? mvVenueSliceBooks(_WaterfallMark.currencyAt(0)) : 0)
        + (n > 1 ? mvVenueSliceBooks(_WaterfallMark.currencyAt(1)) : 0)
        + (n > 2 ? mvVenueSliceBooks(_WaterfallMark.currencyAt(2)) : 0);
    mathint backing = mvVenueSliceBackingEmptyAtZero(e, emptyA, emptyB);
    bool covered = n <= 3 && backing >= aU + tU + books;

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && idsDistinct && covered
        => (emptyA => _WaterfallMark.watermarkOf(_AycVenueA) == 0)
            && (emptyB => _WaterfallMark.watermarkOf(_AycVenueB) == 0),
        "an empty venue ends a covered mark with no watermark");
}
