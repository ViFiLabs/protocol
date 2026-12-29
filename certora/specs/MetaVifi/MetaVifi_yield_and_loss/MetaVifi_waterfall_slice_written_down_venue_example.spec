// A mark after a written-down venue answers again. Own file: its first rule is expected to fail.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_written_down_venue_example_definitions.spec";

// --- high_level ---

// MV-HL-367: a mark books back all of a write-down once its venue answers again.
// NOTE: The client's design document asks for this and calls it not built yet (D145).
// NOTE: The code books the recovery as a gain, at the venue's yearly rate.
// UNSAFE: one currency, one venue written from 100,000 down to 40,000 USDC, worth 100,000 again.
rule hlMvAMarkBooksBackTheWholeWriteDownOfAVenueThatAnswersAgain(env e) {
    setupMvWrittenDownVenueExample(e);
    address v = _WaterfallMark.venueAt(0);

    _WaterfallMark.markYield(e, MV_WRITTEN_DOWN_FLOAT(), MV_WRITTEN_DOWN_FEES());

    assert(_WaterfallMark.watermarkOf(v) == MV_WRITTEN_DOWN_FROM(),
        "the venue is back at 100,000 USDC in the books, all 60,000 of the write-down booked");
}

// --- reachability ---

// MV-RC-312: a mark can book back one week's gain of a write-down and no more.
rule rcMvAMarkCanBookBackOnlyAWeeksGainOfAWriteDown(env e) {
    setupMvWrittenDownVenueExample(e);
    address v = _WaterfallMark.venueAt(0);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, MV_WRITTEN_DOWN_FLOAT(), MV_WRITTEN_DOWN_FEES());

    satisfy(y == MV_WRITTEN_DOWN_WEEK() && newAU == MV_WRITTEN_DOWN_FLOAT() && shortfall == 0
        && _WaterfallMark.watermarkOf(v) == MV_WRITTEN_DOWN_TO() + MV_WRITTEN_DOWN_WEEK(),
        "383.56 of the 60,000 USDC come back at this mark, to the currency's escrow and not to the float");
}
