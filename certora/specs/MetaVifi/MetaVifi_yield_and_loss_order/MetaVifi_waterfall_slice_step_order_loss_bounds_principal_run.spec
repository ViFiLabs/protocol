// A covered loss step completes and books nothing. Own file: each venue's principal is read once per rule.

import "MetaVifi_waterfall_slice_step_order_loss_bounds.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_principal.spec";

// The covered loss step with each venue's principal answered once per rule, the waterfall slice's model: the fixed
// loss step asks a venue with no live value for it, and an empty venue's mark clears.

// MV-UT-47a: one venue's loss step that the read backing covers completes, books nothing and keeps the venue's mark,
// but clears the mark of an empty venue.
rule utMvACoveredLossStepCompletesAndClearsOnlyAnEmptyMark(env e, address venue, uint256 live, uint256 aU,
    uint256 tU, uint256 backing)
{
    require(MV_STEP_IDS_DISTINCT(), "SCOPE: distinct currency ids, the venue slice watermark rule's own premise");
    require(e.msg.value == 0, "SAFE: markYield runs the branch inside a call that carries no ether");
    uint256 marked = _WaterfallMark.watermarkOf(venue);
    require(live < marked, "SAFE: the loss branch, which markYield takes only below the venue's watermark");
    mathint booksBefore = mvWaterfallBooks(aU);
    require(booksBefore + tU <= max_uint256, "SAFE: the booked USDC of a deployment is far below 2^256");
    bool empty = live == 0 && ghostWfVenuePrincipal[venue] == 0;

    uint256 newAU;
    uint256 shortfall;
    newAU, shortfall = _WaterfallMark.markLossStep@withrevert(e, venue, live, aU, tU, backing);
    bool reverted = lastReverted;

    assert(backing >= booksBefore + tU => !reverted && shortfall == 0 && mvWaterfallBooks(newAU) == booksBefore
        && _WaterfallMark.watermarkOf(venue) == (empty ? 0 : marked),
        "a covered loss runs through, leaves the books alone, and clears only an empty venue's mark");
}
