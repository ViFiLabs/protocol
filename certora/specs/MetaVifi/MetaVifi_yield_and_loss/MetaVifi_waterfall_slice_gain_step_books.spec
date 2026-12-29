// A venue's gain step moves the books and the watermarks alike. Own file: the step harness alone.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_mark_steps_definitions.spec";

// MV-HL-05a: one venue's gain step moves the books and the watermarks by the same amount.
rule hlMvTheGainStepMovesWatermarksByExactlyWhatItBooks(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    mathint booksBefore = mvWaterfallBooks(aU);
    mathint watermarksBefore = mvWaterfallWatermarks();

    uint256 y;
    uint256 newAU;
    y, newAU = _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    mathint booksAfter = mvWaterfallBooks(newAU);
    mathint watermarksAfter = mvWaterfallWatermarks();

    assert(booksAfter - booksBefore == watermarksAfter - watermarksBefore,
        "a venue's gain step moves the books and the watermarks by the same amount");
}
