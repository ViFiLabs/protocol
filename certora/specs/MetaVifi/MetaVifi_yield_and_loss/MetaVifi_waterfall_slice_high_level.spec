// A mark moves the books by the watermarks, the pending credit and write-offs. Own file: its own mark definitions.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_high_level_restated_definitions.spec";

// UNSAFE: the conf's optimistic loop bound 3 (_base.conf): a registry of at most three listed venues.

// MV-HL-05d: a mark moves the books by the watermarks' change and pending credit, plus empty venues' write-offs.
// NOTE: Each write-off is exact per loss step; the whole mark bounds them by the zero-principal venues' falls.
rule hlMvTheMarkMovesTheBooksByTheWatermarksThePendingCreditAndWriteOffs(env e, uint256 aU, uint256 tU) {
    mathint booksBefore = mvWaterfallBooks(aU);
    mathint watermarksBefore = mvWaterfallWatermarks();
    mathint pendingBefore = _WaterfallMark.pendingGainOf();
    mathint w0 = _WaterfallMark.watermarkOf(_WaterfallMark.venueAt(0));
    mathint w1 = _WaterfallMark.watermarkOf(_WaterfallMark.venueAt(1));
    mathint w2 = _WaterfallMark.watermarkOf(_WaterfallMark.venueAt(2));

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    mathint writeOffs = (mvWaterfallBooks(newAU) - booksBefore) - (mvWaterfallWatermarks() - watermarksBefore)
        - (pendingBefore - _WaterfallMark.pendingGainOf());
    assert(writeOffs >= 0 && writeOffs <= mvWaterfallZeroPrincipalFalls(w0, w1, w2),
        "past the watermarks and the pending credit, the books move only by write-offs within their venues' falls");
}
