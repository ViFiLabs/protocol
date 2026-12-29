// One start of the venue slice's mark: one currency, two venues at the deployment's settings. Three runs share it.

import "MetaVifi_venue_slice_definitions.spec";

// The day of the mark, seven weeks after both listings.
definition MV_TWO_VENUES_MARK_AT() returns mathint = 1799193600;

// What each venue was last marked at, 400,000 USDC, under the cap of 500,000 the config sets.
definition MV_TWO_VENUES_WATERMARK() returns mathint = 400000000000;

// The two venues, listed with the settings the deployment gives them.
function mvTwoVenuesAsListed(env e) {
    require(to_mathint(e.block.timestamp) == MV_TWO_VENUES_MARK_AT(),
        "SCOPE: one day for the mark, after both listings");
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the first first");
    require(to_mathint(_AycVenueA) > 65535 && to_mathint(_AycVenueB) > 65535 && to_mathint(_WaterfallMark) > 65535
        && to_mathint(_WaterfallMark.usdcToken()) > 65535,
        "SCOPE: the core, its USDC and both venues are contracts, none at a precompile's address");
    // (config: config.toml ayc.gas.8453, the rows of both venues, read_gas and write_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        && currentContract.ayc.params[_AycVenueA].writeGas == 690000
        && currentContract.ayc.params[_AycVenueB].readGas == 70000
        && currentContract.ayc.params[_AycVenueB].writeGas == 260000,
        "SCOPE: each venue's gas limits, as the deployment's config sets");
    // (config: config.toml ayc.max_age, ayc.max_gain_rate_bps, ayc.exposure_cap)
    require(currentContract.ayc.params[_AycVenueA].maxAge == 2592000
        && currentContract.ayc.params[_AycVenueB].maxAge == 2592000,
        "SCOPE: a price counts as fresh for 30 days, as the deployment's config sets");
    require(currentContract.ayc.params[_AycVenueA].maxGainRateBps == 2000
        && currentContract.ayc.params[_AycVenueB].maxGainRateBps == 2000,
        "SCOPE: a venue books at most 20% a year, as the deployment's config sets");
    require(currentContract.ayc.params[_AycVenueA].exposureCap == 500000000000
        && currentContract.ayc.params[_AycVenueB].exposureCap == 500000000000,
        "SCOPE: a cap of 500,000 USDC for each venue, as the deployment's config sets");
}

// The core's books: one currency with an escrow and nothing else, and some idle USDC.
function mvTwoVenuesBooks() {
    require(_WaterfallMark.currencyCount() == 1, "SCOPE: one currency, the deployment's count");
    bytes32 id = _WaterfallMark.currencyAt(0);
    require(id != to_bytes32(0), "SAFE: registration refuses the zero id");
    require(currentContract.currencies[id].sU == 100000000000 && currentContract.currencies[id].hU == 0
        && currentContract.currencies[id].qU == 0 && currentContract.currencies[id].bU == 0,
        "SCOPE: the currency's escrow at 100,000 USDC, no hub, fee or rent book");
    require(ghostERC20Balances128[_WaterfallMark.usdcToken()][_WaterfallMark] == 200000000000,
        "SCOPE: the core's idle USDC at 200,000");
    require(currentContract.ayc.pendingGain == 0, "SCOPE: no paid-out gain waiting for this mark");
}

// The first venue answers every read: its value is its watermark, its price is of this block.
function mvTwoVenuesFirstAnswers(env e) {
    uint256 s = _AycVenueA.stateCount();
    require(_WaterfallMark.watermarkOf(_AycVenueA) == MV_TWO_VENUES_WATERMARK(),
        "SCOPE: the first venue last marked at 400,000 USDC");
    require(!_AycVenueA.refusesValuationAt(s) && _AycVenueA.valuationAt(s) == MV_TWO_VENUES_WATERMARK(),
        "SCOPE: the first venue answers its value read with its watermark, no gain and no loss");
    require(!_AycVenueA.refusesPriceUpdatedAtAt(s) && _AycVenueA.priceUpdatedAtAt(s) == e.block.timestamp,
        "SCOPE: the first venue's price is of this block, as a lending vault's always is");
    require(!_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) == MV_TWO_VENUES_WATERMARK(),
        "SCOPE: the first venue answers its principal read, 400,000 USDC put in");
}
