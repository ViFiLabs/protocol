// With no live currency, a mark and the gain its venue reads. Own file: its own definitions of the no-live mark.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_no_live_gain_definitions.spec";

// --- unit_tests ---

// MV-UT-127: with no live currency, a mark books a gain its one venue reads and the backing covers.
rule utMvAMarkWithNoLiveCurrencyBooksAGainItReads(env e, uint256 aU, uint256 tU) {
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
    assert(m == 1 && noLive && backedGain => newAU > aU || y > 0, "the float or an escrow takes part of what was read");
}

// --- reachability ---

// MV-RC-221: with no live currency, a mark can book none of a gain its one venue reads and the backing covers.
rule rcMvAMarkWithNoLiveCurrencyCanBookNoneOfABackedGain(env e, uint256 aU, uint256 tU) {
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
    satisfy(m == 1 && noLive && backedGain && y == 0 && newAU == aU,
        "a mark with no live currency can book none of a backed gain");
}
