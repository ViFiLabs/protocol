import "MetaVifi_venue_slice_mark_backing_definitions.spec";

// One covered point of the venue slice: one currency, the two stand-ins listed, the first unread and held at its
// watermark, the second read below its watermark, the backing still covering every booked dollar.
function mvVenueSlicePinCoveredPoint(env e, uint256 aU, uint256 tU) {
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the first first");
    require(_WaterfallMark.currencyCount() == 1, "SCOPE: one currency, the deployment's count");
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    require(_WaterfallMark.escrowOf(c0) == 750000000000 && _WaterfallMark.hubOf(c0) == 0
        && _WaterfallMark.vaultFeeOf(c0) == 0 && _WaterfallMark.rentOf(c0) == 0,
        "SCOPE: the currency's escrow at 750,000 USDC, no hub, fee or rent book");
    require(aU == 200000000000 && tU == 1000000000000, "SCOPE: the float at 200,000 USDC and tU at 1,000,000");
    require(ghostERC20Balances128[_WaterfallMark.usdcToken()][_WaterfallMark] == 100000000000,
        "SCOPE: the core's idle USDC at 100,000");
    require(_WaterfallMark.watermarkOf(_AycVenueA) == 1000000000000
        && _WaterfallMark.watermarkOf(_AycVenueB) == 1000000000000, "SCOPE: both venues marked at 1,000,000 USDC");
    uint256 sA = _AycVenueA.stateCount();
    require(_AycVenueA.refusesValuationAt(sA), "SCOPE: the first venue refuses its valuation, so it reads unread");
    uint256 sB = _AycVenueB.stateCount();
    require(!_AycVenueB.refusesValuationAt(sB) && _AycVenueB.valuationAt(sB) == 900000000000,
        "SCOPE: the second venue reads 900,000 USDC, 100,000 under its watermark");
    require(!_AycVenueB.refusesPriceUpdatedAtAt(sB) && _AycVenueB.priceUpdatedAtAt(sB) == e.block.timestamp,
        "SCOPE: the second venue's price time is the block's, fresh for any age");
    require(ghostMvVenueSliceExposureCap256[_AycVenueB] > 0, "SCOPE: the second venue's cap above zero");
}
