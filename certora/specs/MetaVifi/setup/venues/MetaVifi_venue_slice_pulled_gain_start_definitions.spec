// The start of MV-HL-261b and MV-RC-292: inside a sale whose payout takes more from the first venue than its watermark.

import "MetaVifi_venue_slice_inside_a_sale_definitions.spec";

// The sale has redeemed 271,042.084169 USDC and pays 270,500 of them: the core's 10,000 of idle USDC and 260,500 from
// the first venue, marked at 260,000 and worth 261,000 after seven weeks.
function setupMvPulledGainInsideTheSale(env e) {
    setupMvInsideASale(e, 128357915831, 1142084169);
    mvExampleFirstVenueIsWorth(261000000000);
    mvExampleFirstVenuePays(260500000000, 260500000000);
    mvExampleFirstVenueIsLeftWith(e, 500000000, 498084291);
    require(to_mathint(ghostEmptiedMarkedAt[_AycVenueA]) == MV_EMPTIED_LISTED_AT(),
        "SCOPE: no mark since the first venue's deposit, on the day of its listing");
}

// The sale's last step: the core sends the USDC to the seller (MetaVifi._payOut).
function mvTheSalePaysItsSeller(env e, uint256 amount) {
    bool paid = transferERC20CVL(_WaterfallMark.usdcToken(), _WaterfallMark, e.msg.sender, amount);
}
