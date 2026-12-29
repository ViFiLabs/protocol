// What one venue's gain or loss step keeps and books. Own file: by topic only; the run files of its rules import it.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_step_order_definitions.spec";

// MV-HL-150a: one venue's loss step never raises a hub, a vault fee share or the float.
rule hlMvTheLossStepNeverRaisesAHubAFeeShareOrTheFloat(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 backing, bytes32 id)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    uint256 hubBefore = _WaterfallMark.hubOf(id);
    uint256 feeBefore = _WaterfallMark.vaultFeeOf(id);

    uint256 newAU;
    uint256 shortfall;
    newAU, shortfall = _WaterfallMark.markLossStep(e, venue, live, aU, tU, backing);

    assert(_WaterfallMark.hubOf(id) <= hubBefore && _WaterfallMark.vaultFeeOf(id) <= feeBefore && newAU <= aU,
        "a loss step never raises a hub, a vault fee share or the float");
}

// MV-HL-150b: one venue's gain step keeps the hubs, vault fee shares, rent books and float.
rule hlMvTheGainStepKeepsTheHubsSharesRentBooksAndFloat(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking, bytes32 id)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    uint256 hubBefore = _WaterfallMark.hubOf(id);
    uint256 feeBefore = _WaterfallMark.vaultFeeOf(id);
    uint256 rentBefore = _WaterfallMark.rentOf(id);

    uint256 y;
    uint256 newAU;
    y, newAU = _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(_WaterfallMark.hubOf(id) == hubBefore && _WaterfallMark.vaultFeeOf(id) == feeBefore
        && _WaterfallMark.rentOf(id) == rentBefore && newAU == aU,
        "a gain step leaves every hub, fee share, rent book and the float as they were");
}

// MV-HL-150h: one venue's gain step lowers no escrow.
rule hlMvTheGainStepLowersNoEscrow(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking, bytes32 id)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    uint256 escrowBefore = _WaterfallMark.escrowOf(id);

    _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(_WaterfallMark.escrowOf(id) >= escrowBefore, "a gain step lowers no escrow");
}

// MV-HL-150c: one venue's loss step changes no terminated flag, currency list or venue list.
rule hlMvTheLossStepKeepsTheTerminatedFlagsAndBothLists(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 backing, bytes32 id, uint256 i, uint256 j)
{
    bool terminatedBefore = _WaterfallMark.isTerminated(id);
    uint256 currencyCountBefore = _WaterfallMark.currencyCount();
    bytes32 currencyBefore = _WaterfallMark.currencyAt(i);
    uint256 venueCountBefore = _WaterfallMark.venueCount();
    address venueBefore = _WaterfallMark.venueAt(j);

    _WaterfallMark.markLossStep(e, venue, live, aU, tU, backing);

    assert(_WaterfallMark.isTerminated(id) == terminatedBefore, "a loss step leaves every terminated flag as it was");
    assert(_WaterfallMark.currencyCount() == currencyCountBefore && _WaterfallMark.currencyAt(i) == currencyBefore,
        "a loss step leaves the currency list's count and slots as they were");
    assert(_WaterfallMark.venueCount() == venueCountBefore && _WaterfallMark.venueAt(j) == venueBefore,
        "a loss step leaves the venue list's count and slots as they were");
}

// MV-HL-150d: one venue's gain step changes no terminated flag, currency list or venue list.
rule hlMvTheGainStepKeepsTheTerminatedFlagsAndBothLists(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking, bytes32 id, uint256 i, uint256 j)
{
    bool terminatedBefore = _WaterfallMark.isTerminated(id);
    uint256 currencyCountBefore = _WaterfallMark.currencyCount();
    bytes32 currencyBefore = _WaterfallMark.currencyAt(i);
    uint256 venueCountBefore = _WaterfallMark.venueCount();
    address venueBefore = _WaterfallMark.venueAt(j);

    _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(_WaterfallMark.isTerminated(id) == terminatedBefore, "a gain step leaves every terminated flag as it was");
    assert(_WaterfallMark.currencyCount() == currencyCountBefore && _WaterfallMark.currencyAt(i) == currencyBefore,
        "a gain step leaves the currency list's count and slots as they were");
    assert(_WaterfallMark.venueCount() == venueCountBefore && _WaterfallMark.venueAt(j) == venueBefore,
        "a gain step leaves the venue list's count and slots as they were");
}

// MV-HL-156a: one venue's loss step never raises its watermark.
rule hlMvTheLossStepNeverRaisesAWatermark(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 backing)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(venue);

    _WaterfallMark.markLossStep(e, venue, live, aU, tU, backing);

    assert(_WaterfallMark.watermarkOf(venue) <= watermarkBefore, "a loss step never raises its venue's watermark");
}

// MV-HL-156c: one venue's loss step leaves every other venue's watermark as it was.
rule hlMvTheLossStepLeavesEveryOtherWatermark(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 backing, address otherVenue)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    uint256 otherBefore = _WaterfallMark.watermarkOf(otherVenue);

    _WaterfallMark.markLossStep(e, venue, live, aU, tU, backing);

    assert(otherVenue != venue => _WaterfallMark.watermarkOf(otherVenue) == otherBefore,
        "a loss step leaves every other venue's watermark as it was");
}

// MV-HL-185: one venue's loss step books no more than its venue's fall below the watermark.
rule hlMvTheLossStepBooksNoMoreThanItsVenuesFall(env e, address venue, uint256 live, uint256 aU, uint256 tU,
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

// MV-HL-156b: in one venue's gain step its watermark rises at most to the value read.
// NOTE: Proved and reached at loop bound 2 with mulDiv bracketed, while at bound 3 the shares' sum does not finish.
rule hlMvTheGainStepRaisesAWatermarkNoHigherThanTheValueRead(env e, address venue, uint256 live, uint256 aU,
    uint256 tU, uint256 gainBacking)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    require(MV_STEP_IDS_DISTINCT(), "SCOPE: distinct currency ids, the venue slice watermark rule's own premise");
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(venue);

    _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(venue);
    assert(watermarkAfter > watermarkBefore => watermarkAfter <= live,
        "a gain step raises its venue's watermark no higher than the value it read");
}

// MV-HL-156d: in one venue's gain step no other venue's watermark moves.
rule hlMvTheGainStepLeavesEveryOtherWatermark(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking, address otherVenue)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    require(MV_STEP_IDS_DISTINCT(), "SCOPE: distinct currency ids, the venue slice watermark rule's own premise");
    uint256 otherBefore = _WaterfallMark.watermarkOf(otherVenue);

    _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(otherVenue != venue => _WaterfallMark.watermarkOf(otherVenue) == otherBefore,
        "a gain step leaves every other venue's watermark as it was");
}

// MV-HL-180: one venue's gain step books no more than the read backing covers.
// NOTE: Proved in parts at loop bound 2, mulDiv bracketed; the bracket's SAFE bind is the shipped floor's quotient.
// PROVED: hlMvTheGainStepBooksNoMoreThanTheRoomTheBackingLeaves, hlMvTheGainStepMovesWatermarksByExactlyWhatItBooks
// PROVED: hlMvTheGainStepRaisesAWatermarkNoHigherThanTheValueRead, hlMvTheGainStepLeavesEveryOtherWatermark
// PROVED: hlMvTheGainStepRaisesItsWatermarkByExactlyWhatItReturns, hlMvTheGainStepKeepsTheTerminatedFlagsAndBothLists
rule hlMvTheGainStepBooksNoMoreThanTheReadBackingCovers(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    require(MV_STEP_IDS_DISTINCT(), "SCOPE: distinct currency ids, the venue slice watermark rule's own premise");

    uint256 y;
    uint256 newAU;
    y, newAU = _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(y > 0 => mvWaterfallBooks(newAU) + tU <= gainBacking,
        "a gain step books no more than the read backing covers");
}

// MV-HL-180d: one venue's gain step books no more than its venue's rise in value.
// NOTE: Proved in parts at loop bound 2, mulDiv bracketed; the bracket's SAFE bind is the shipped floor's quotient.
// PROVED: hlMvTheGainStepBooksNoMoreThanTheRoomTheBackingLeaves, hlMvTheGainStepMovesWatermarksByExactlyWhatItBooks
// PROVED: hlMvTheGainStepRaisesAWatermarkNoHigherThanTheValueRead, hlMvTheGainStepLeavesEveryOtherWatermark
// PROVED: hlMvTheGainStepRaisesItsWatermarkByExactlyWhatItReturns, hlMvTheGainStepKeepsTheTerminatedFlagsAndBothLists
rule hlMvTheGainStepBooksNoMoreThanItsVenuesRise(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    require(MV_STEP_IDS_DISTINCT(), "SCOPE: distinct currency ids, the venue slice watermark rule's own premise");
    uint256 marked = _WaterfallMark.watermarkOf(venue);

    uint256 y;
    uint256 newAU;
    y, newAU = _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(y <= live - marked, "a gain step books no more than its venue's rise in value");
}
