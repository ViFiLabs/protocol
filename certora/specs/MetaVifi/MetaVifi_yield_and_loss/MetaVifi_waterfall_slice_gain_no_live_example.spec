// A mark a day after the last currency closed, one venue in gain. Own file: its first rule is expected to fail.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_no_live_gain_example_definitions.spec";

// --- high_level ---

// MV-HL-242d: with no live currency, a mark books the gain its venue earned in a day.
// UNSAFE: one closed currency, one venue of 300,000 USDC and one day's gain of 40, inside the venue's gain rate.
rule hlMvAMarkWithNoLiveCurrencyBooksTheGainOfADay(env e) {
    setupMvNoLiveGainExample(e);
    mvNoLiveExampleWholeRealStart(e);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, MV_NO_LIVE_FLOAT(), MV_NO_LIVE_FEES());

    assert(newAU > MV_NO_LIVE_FLOAT() || y > 0, "the float or an escrow takes part of the 40 USDC the venue earned");
}

// --- reachability ---

// MV-RC-294: with no live currency, a mark can leave a day's venue gain unbooked.
rule rcMvAMarkWithNoLiveCurrencyCanLeaveTheGainOfADay(env e) {
    setupMvNoLiveGainExample(e);
    address v = _WaterfallMark.venueAt(0);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, MV_NO_LIVE_FLOAT(), MV_NO_LIVE_FEES());

    satisfy(y == 0 && newAU == MV_NO_LIVE_FLOAT() && shortfall == 0
        && _WaterfallMark.watermarkOf(v) == MV_NO_LIVE_DEPLOYED(),
        "the 40 USDC stay in the venue: no yield, the float and the watermark kept");
}
