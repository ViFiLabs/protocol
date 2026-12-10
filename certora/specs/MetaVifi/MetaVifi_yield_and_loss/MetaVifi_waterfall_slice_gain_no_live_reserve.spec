// No live currency: a mark books a read gain the backing covers past the reserve. Own file: its own definitions of the reserve.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_no_live_gain_reserve_definitions.spec";

// The no-live mark's gain as the fixed mark reads it: a gain may draw only on readable backing after the rounding
// buffer and past the claims it books, each currency's four books among them (WaterfallLib._markContext, _markGain).

// --- unit_tests ---

// MV-UT-127a: with no live currency, a mark books a gain its venue reads and the backing covers past the reserve.
rule utMvAMarkWithNoLiveCurrencyBooksAGainItReadsPastTheReserve(env e, uint256 aU, uint256 tU) {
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
    assert(m == 1 && noLive && backedGain => newAU > aU || y > 0, "the float or an escrow takes part of what was read");
}

// --- reachability ---

// MV-RC-217: with no live currency, a mark can leave unbooked a gain the backing covers past a nonzero reserve.
rule rcMvAMarkWithNoLiveCurrencyCanReadAGainPastTheReserve(env e, uint256 aU, uint256 tU) {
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
    satisfy(m == 1 && noLive && backedGain && ghostWfRoundingReserve > 0 && y == 0 && newAU == aU,
        "a mark with no live currency can leave a backed gain unbooked");
}
