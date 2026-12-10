// A loss step moves the books by the watermarks' change and a write-off. Own file: the step harness without the step order setup.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_mark_steps_writeoff_definitions.spec";

// MV-HL-05e: a loss step moves the books by the watermarks' change plus an emptied venue's write-off.
// NOTE: The write-off is the emptied venue's mark less the loss its step absorbed: all of the mark when backing covers.
rule hlMvTheLossStepMovesTheBooksByTheWatermarksPlusAnEmptiedVenuesWriteOff(env e, address venue, uint256 live,
    uint256 aU, uint256 tU, uint256 backing)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: loop_iter 3: markYield marks only the first three venues");
    mathint marked = _WaterfallMark.watermarkOf(venue);
    mathint booked = aU + tU + mvWaterfallSlotEscrows();
    mathint residual = booked <= backing ? 0 : (booked - backing < marked - live ? booked - backing : marked - live);
    bool emptied = live == 0 && wfVenuePrincipalCVL(venue) == 0;
    mathint booksBefore = mvWaterfallBooks(aU);
    mathint watermarksBefore = mvWaterfallWatermarks();

    uint256 newAU;
    uint256 shortfall;
    newAU, shortfall = _WaterfallMark.markLossStep(e, venue, live, aU, tU, backing);

    mathint writeOff = emptied ? marked - residual : 0;
    assert(mvWaterfallBooks(newAU) - booksBefore == mvWaterfallWatermarks() - watermarksBefore + writeOff,
        "a loss step moves the books by the watermarks' change plus an emptied venue's write-off");
}
