// A mark after a payout emptied a venue that had lost value. Own file: its first rule is expected to fail.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_emptied_venue_start_definitions.spec";

// --- high_level ---

// MV-HL-155c: a mark keeps a silent venue's watermark.
// NOTE: The mark runs alone, on the state a payout of 230,000 USDC leaves once its USDC is out of the core. The state
// was worked out by hand from that payout's figures; no run plays the payout before the mark.
// UNSAFE: one currency, two venues and one mark, after that payout emptied a venue that had lost 40,000 USDC.
// UNSAFE: its starting state was worked out by hand; no run plays the payout before the mark
rule hlMvTheMarkKeepsTheWatermarkOfAVenueAPayoutEmptied(env e) {
    setupMvEmptiedVenueAfterThePayout(e);

    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueA);

    _WaterfallMark.markYield(e, MV_EXAMPLE_FLOAT(), MV_EXAMPLE_FEES());

    assert(_WaterfallMark.watermarkOf(_AycVenueA) == watermarkBefore,
        "the first venue, emptied and unread, still stands at what the payout left");
}

// --- reachability ---

// MV-RC-291: a mark can clear an emptied silent venue's watermark against the float.
// NOTE: The mark runs alone, on the state a payout of 230,000 USDC leaves once its USDC is out of the core.
rule rcMvAMarkCanClearTheWatermarkOfAnEmptiedSilentVenue(env e) {
    setupMvEmptiedVenueAfterThePayout(e);

    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueA);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, MV_EXAMPLE_FLOAT(), MV_EXAMPLE_FEES());

    satisfy(watermarkBefore == 40000000000 && _WaterfallMark.watermarkOf(_AycVenueA) == 0
        && newAU == 9650000000 && y == 0 && shortfall == 0,
        "40,000 USDC leaves the first venue's row and the vault's claim pays for it");
}
