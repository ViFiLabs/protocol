// A loss step books no more than its venue's fall. Own file: by topic only; it could join waterfall_slice_step_order.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_step_order_definitions.spec";

// MV-UT-48: one venue's loss step books no more than its venue's fall below the watermark.
rule utMvTheLossStepBooksNoMoreThanItsVenuesFall(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 backing)
{
    mathint marked = _WaterfallMark.watermarkOf(venue);
    mathint booksBefore = mvWaterfallBooks(aU);

    uint256 newAU;
    uint256 shortfall;
    newAU, shortfall = _WaterfallMark.markLossStep(e, venue, live, aU, tU, backing);

    assert(booksBefore - mvWaterfallBooks(newAU) <= marked - live,
        "the float and books fall by at most the venue's drop under its mark");
}
