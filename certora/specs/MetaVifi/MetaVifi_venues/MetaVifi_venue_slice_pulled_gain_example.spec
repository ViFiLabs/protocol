// A payout that takes more from an open venue than its watermark. Own file: its first rule is expected to fail.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_pulled_gain_start_definitions.spec";

// --- high_level ---

// MV-HL-261b: a payout past an open venue's watermark lowers the watermark by all it takes.
// NOTE: The start is inside a sale, its books already lowered. Those books were worked out by hand; no run plays the
// sale's steps before the payout.
// UNSAFE: one currency, two venues and one payout of 270,500 USDC, 260,500 of it from a venue marked at 260,000.
// UNSAFE: its starting books were worked out by hand; no run plays the sale's steps before the payout
rule hlMvAPayoutPastAnOpenVenuesWatermarkLowersItByAllItTakes(env e) {
    setupMvPulledGainInsideTheSale(e);
    mathint watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueA);

    _WaterfallMark.fund(e, 270500000000);

    assert(watermarkBefore - _WaterfallMark.watermarkOf(_AycVenueA) == to_mathint(_AycVenueA.lastAsked()),
        "the first venue's row falls by the whole pull, its unbooked gain too");
}

// --- reachability ---

// MV-RC-292: a payout can leave part of an open venue's gain pending until the next mark.
// NOTE: The next mark books the pending 500 USDC with no rise of the venue's watermark; what the watermark rises by is
// the gain on the 500 USDC still in the venue, booked at the venue's own rate.
// NOTE: The start of the rule above word for word. The sale's USDC leaves the core before the mark, as in the code.
rule rcMvAPayoutCanLeaveAVenuesGainPendingUntilTheNextMark(env e) {
    setupMvPulledGainInsideTheSale(e);

    _WaterfallMark.fund(e, 270500000000);
    uint256 watermarkBetween = _WaterfallMark.watermarkOf(_AycVenueA);
    uint256 pendingBetween = _WaterfallMark.pendingGainOf();
    mvTheSalePaysItsSeller(e, 270500000000);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, MV_EXAMPLE_FLOAT(), MV_EXAMPLE_FEES());

    satisfy(watermarkBetween == 0 && pendingBetween == 500000000 && _WaterfallMark.pendingGainOf() == 0
        && y == _WaterfallMark.watermarkOf(_AycVenueA) + 500000000 && newAU == MV_EXAMPLE_FLOAT() && shortfall == 0,
        "the pull empties the first venue's row, and the mark books the amount past it");
}
