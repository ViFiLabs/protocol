// A mark books at most a week of gain at 50 % a year. Own file: by topic only; it could join waterfall_slice_second_mark_gain.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_high_level_definitions.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";

// MV-UT-157: a mark books on a venue at most seven days of gain at 50 % a year on its watermark.
// NOTE: One listed venue whose read is at most twice its watermark.
rule utMvAMarkBooksAtMostAWeekAtTheTopGainRate(env e, uint256 aU, uint256 tU) {
    bool one = _WaterfallMark.venueCount() == 1;
    address v0 = _WaterfallMark.venueAt(0);
    mathint w0 = _WaterfallMark.watermarkOf(v0);
    mathint read = ghostWfVenueValue[v0];

    _WaterfallMark.markYield(e, aU, tU);
    mathint booked = _WaterfallMark.watermarkOf(v0) - w0;

    assert(one && read <= 2 * w0 => booked * 730 <= w0 * 7,
        "no single mark lifts a watermark past a week at the top gain rate");
}

// MV-RC-83: a mark can book on a venue more than seven days of gain at 50 % a year on its watermark.
rule rcMvAMarkCanBookMoreThanAWeekAtTheTopGainRate(env e, uint256 aU, uint256 tU) {
    bool one = _WaterfallMark.venueCount() == 1;
    address v0 = _WaterfallMark.venueAt(0);
    mathint w0 = _WaterfallMark.watermarkOf(v0);
    mathint read = ghostWfVenueValue[v0];

    _WaterfallMark.markYield(e, aU, tU);
    mathint booked = _WaterfallMark.watermarkOf(v0) - w0;

    satisfy(one && read <= 2 * w0 && booked * 730 > w0 * 7,
        "one mark can lift a watermark past a week at the top gain rate");
}
