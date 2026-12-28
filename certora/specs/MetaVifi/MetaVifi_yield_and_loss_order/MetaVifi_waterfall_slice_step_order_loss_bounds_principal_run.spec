// A covered loss step completes and books nothing. Own file: each venue's principal is read once per rule.

import "MetaVifi_waterfall_slice_step_order.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_principal.spec";
// The time since the venue's last mark is free: a stored mark time is never later than now, so it stops no step.
import "../setup/waterfall/MetaVifi_waterfall_slice_venue_clock_definitions.spec";

// The covered loss step with each venue's principal answered once per rule, the waterfall slice's model: the fixed
// loss step asks a venue with no live value for it, and an empty venue's mark clears.

// MV-HL-184a: a covered loss step completes, books nothing and clears only an empty venue's watermark.
rule hlMvACoveredLossStepCompletesAndClearsOnlyAnEmptyMark(env e, address venue, uint256 live, uint256 aU,
    uint256 tU, uint256 backing)
{
    require(MV_STEP_IDS_DISTINCT(), "SCOPE: distinct currency ids, the venue slice watermark rule's own premise");
    require(mvStepSendsNoEther(e), "SAFE: markYield runs the branch inside a call that carries no ether");
    require(mvStepIsTheLossBranch(venue, live),
        "SAFE: the loss branch, which markYield takes only below the venue's watermark");
    require(mvStepBooksFitInAWord(aU, tU), "SAFE: the booked USDC of a deployment is far below 2^256");
    uint256 marked = _WaterfallMark.watermarkOf(venue);
    mathint booksBefore = mvWaterfallBooks(aU);
    bool covered = mvStepLossCovered(aU, tU, backing);
    bool empty = live == 0 && ghostWfVenueAnswers[venue][to_bytes4(0xba5d3078)] && ghostWfVenuePrincipal[venue] == 0;

    uint256 newAU;
    uint256 shortfall;
    newAU, shortfall = _WaterfallMark.markLossStep@withrevert(e, venue, live, aU, tU, backing);
    bool reverted = lastReverted;

    assert(covered => !reverted && shortfall == 0 && mvWaterfallBooks(newAU) == booksBefore
        && _WaterfallMark.watermarkOf(venue) == (empty ? 0 : marked),
        "a covered loss runs through, leaves the books alone, and clears only an empty venue's mark");
}
