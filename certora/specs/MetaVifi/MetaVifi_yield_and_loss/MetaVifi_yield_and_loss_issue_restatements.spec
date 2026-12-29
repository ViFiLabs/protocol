// What a mark books at most, and what it books with no live currency. Own file: new rules only.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_no_live_gain_reserve_definitions.spec";

// AycLib's AYC_GAIN_RATE_MAX_BPS, the top gain rate listAdapter admits.
definition WF_GAIN_RATE_MAX_BPS_CVL() returns mathint = 5000;

// --- high_level ---

// MV-HL-266a: a mark books per venue at most a week's gain at 50 % a year.
// NOTE: The gain is counted on the larger of the venue's watermark and its principal.
// NOTE: AycLib.gainAllowance bounds one mark's gain on
// max(watermark, principal) at the venue's rate for at most AYC_GAIN_ELAPSED_CAP, seven days.
rule hlMvAMarkBooksAtMostAWeekAtTheTopGainRateOnTheLargerBase(env e, uint256 aU, uint256 tU) {
    require(mvWaterfallIdsDistinct(), "TRUSTED: the factory registers an id once (CurrencyExists)");
    bool one = _WaterfallMark.venueCount() == 1;
    address v0 = _WaterfallMark.venueAt(0);
    require(currentContract.ayc.params[v0].maxGainRateBps <= WF_GAIN_RATE_MAX_BPS_CVL(),
        "SAFE: listAdapter admits a gain rate of 1,000 to 5,000 bps, and no setter writes it");
    mathint w0 = _WaterfallMark.watermarkOf(v0);
    mathint principal = ghostWfVenuePrincipal[v0];
    mathint base = w0 > principal ? w0 : principal;

    _WaterfallMark.markYield(e, aU, tU);
    mathint booked = _WaterfallMark.watermarkOf(v0) - w0;

    assert(one => booked * 730 <= base * 7,
        "no single mark lifts a watermark past a week at the top gain rate on its larger base");
}

// MV-HL-242b: with no live currency, a mark books no gain, though the backing covers it.
rule hlMvAMarkWithNoLiveCurrencyDefersAGainItReads(env e, uint256 aU, uint256 tU) {
    require(mvWaterfallIdsDistinct(), "TRUSTED: the factory registers an id once (CurrencyExists)");
    uint256 m = _WaterfallMark.venueCount();
    address v0 = _WaterfallMark.venueAt(0);
    mathint w0 = _WaterfallMark.watermarkOf(v0);
    mathint idle = ghostWfTokenBalance[_WaterfallMark.usdcToken(e)][_WaterfallMark];
    mathint escrows = mvWaterfallBookedEscrows();
    bool noLive = mvWaterfallNoLiveCurrency();
    bool trusted = wfGainReadTrusted(e, v0);
    mathint read = wfGainReadValue(v0, w0);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    bool backedGain = trusted && read > w0 && idle + read > aU + tU + escrows;
    assert(m == 1 && noLive && backedGain => y == 0 && newAU == aU && _WaterfallMark.watermarkOf(v0) == w0,
        "with no live currency the gain stays unbooked: no yield, the float and the watermark kept");
}

// MV-HL-242c: with no live currency, a mark books no gain, even one covered past the reserve.
rule hlMvAMarkWithNoLiveCurrencyDefersAGainItReadsPastTheReserve(env e, uint256 aU, uint256 tU) {
    require(mvWaterfallIdsDistinct(), "TRUSTED: the factory registers an id once (CurrencyExists)");
    uint256 m = _WaterfallMark.venueCount();
    address v0 = _WaterfallMark.venueAt(0);
    mathint w0 = _WaterfallMark.watermarkOf(v0);
    mathint idle = ghostWfTokenBalance[_WaterfallMark.usdcToken(e)][_WaterfallMark];
    mathint escrows = mvWaterfallBookedEscrows();
    bool noLive = mvWaterfallNoLiveCurrency();
    bool trusted = wfGainReadTrusted(e, v0);
    mathint read = wfGainReadValue(v0, w0);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    bool backedGain = trusted && read > w0 && idle + read > aU + tU + escrows + ghostWfRoundingReserve;
    assert(m == 1 && noLive && backedGain => y == 0 && newAU == aU && _WaterfallMark.watermarkOf(v0) == w0,
        "with no live currency the gain stays unbooked: no yield, the float and the watermark kept");
}

// --- reachability ---

// MV-RC-272: a mark can complete with one venue, under MV-HL-266a's own premises.
rule rcMvAMarkWithOneVenueCanComplete(env e, uint256 aU, uint256 tU) {
    require(mvWaterfallIdsDistinct(), "TRUSTED: the factory registers an id once (CurrencyExists)");
    bool one = _WaterfallMark.venueCount() == 1;
    address v0 = _WaterfallMark.venueAt(0);
    require(currentContract.ayc.params[v0].maxGainRateBps <= WF_GAIN_RATE_MAX_BPS_CVL(),
        "SAFE: listAdapter admits a gain rate of 1,000 to 5,000 bps, and no setter writes it");

    _WaterfallMark.markYield(e, aU, tU);

    satisfy(one, "a mark over one venue can go through");
}
