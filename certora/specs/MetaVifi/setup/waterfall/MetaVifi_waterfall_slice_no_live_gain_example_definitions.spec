// The start of the no-live gain's example, which its spec imports: the last currency closed, one venue holding float.

import "MetaVifi_waterfall_slice_no_live_gain_reserve_definitions.spec";
import "MetaVifi_waterfall_slice_admitted_start_definitions.spec";
import "MetaVifi_waterfall_slice_venue_clock_definitions.spec";

// ==================== Definitions ====================

// The vault's float after 400,000 USDC of deposits, one registration and the close of that currency.
definition MV_NO_LIVE_FLOAT() returns uint256 = 398999999999;

// The manager's fee book, the 0.25% entry fee of those deposits.
definition MV_NO_LIVE_FEES() returns uint256 = 1000000000;

// What the Allocator put into the venue, in USDC units.
definition MV_NO_LIVE_DEPLOYED() returns uint256 = 300000000000;

// The one venue: open, never silent, on the settings the deployment lists its first venue with.
function mvNoLiveExampleVenue(address v) {
    require(_WaterfallMark.venueCount() == 1, "UNSAFE: one venue listed");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(currentContract.ayc.params[v].readGas == 280000, "SCOPE: the first venue's read cap in the config");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
    require(currentContract.ayc.params[v].writeGas == 690000, "SCOPE: the first venue's withdrawal cap in the config");
    // (config: config.toml ayc.max_age, ayc.max_gain_rate_bps, ayc.exposure_cap)
    require(currentContract.ayc.params[v].maxAge == 2592000 && currentContract.ayc.params[v].maxGainRateBps == 2000
        && currentContract.ayc.params[v].exposureCap == 500000000000,
        "SCOPE: a price age of 30 days, a gain rate of 20% a year and a cap of 500,000 USDC, as the config sets");
    require(currentContract.ayc.silentSince[v] == 0, "SCOPE: no mark has seen the venue silent");
    require(currentContract.ayc.roundingReserve == 0 && currentContract.ayc.pendingGain == 0,
        "SCOPE: the rounding reserve after a first deposit into one venue, and no pending gain");
}

// The books: the one currency closed, its escrow left at the claim of its holders.
// They are those the core's own steps leave from its first deposit on.
function mvNoLiveExampleBooks(address token, address v) {
    require(_WaterfallMark.currencyCount() == 1, "SCOPE: one currency, the deployment's count");
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    require(_WaterfallMark.isTerminated(c0), "SCOPE: the currency is closed");
    require(_WaterfallMark.escrowOf(c0) == 10000000001 && _WaterfallMark.hubOf(c0) == 0
        && _WaterfallMark.vaultFeeOf(c0) == 0 && _WaterfallMark.rentOf(c0) == 0,
        "SCOPE: the close leaves the holders' claim of 10,000 USDC, rounded up, and no other book of the currency");
    require(ghostWfTokenBalance[token][_WaterfallMark] == 110000000000, "SCOPE: the core's idle USDC at 110,000");
    require(_WaterfallMark.watermarkOf(v) == MV_NO_LIVE_DEPLOYED(),
        "SCOPE: the venue marked at the 300,000 USDC the Allocator deployed");
}

// The mark's reads: a day after the close the venue answers 40 USDC more than its watermark, at a fresh price.
function mvNoLiveExampleReads(env e, address v) {
    // valuationInUSDC(), priceUpdatedAt() and principal()
    require(ghostWfVenueAnswers[v][to_bytes4(0xd3f6ed0f)] && ghostWfVenueAnswers[v][to_bytes4(0xb11c4eec)]
        && ghostWfVenueAnswers[v][to_bytes4(0xba5d3078)], "SCOPE: the venue answers every read");
    require(ghostWfVenueValue[v] == 300040000000 && ghostWfVenuePriceTime[v] == e.block.timestamp,
        "SCOPE: the venue has earned 40 USDC, 4.87% a year, and its price is fresh");
    require(ghostWfVenuePrincipal[v] == MV_NO_LIVE_DEPLOYED(), "SCOPE: the principal is the deposit");
    require(ghostWfVenueElapsed[v] == 86400, "SCOPE: one day since the close, whose own mark was the venue's last");
}

function setupMvNoLiveGainExample(env e) {
    setupEnv(e);
    address token = _WaterfallMark.usdcToken(e);
    requireWfStartAsHeld(token);
    address v = _WaterfallMark.venueAt(0);
    mvNoLiveExampleVenue(v);
    mvNoLiveExampleBooks(token, v);
    mvNoLiveExampleReads(e, v);
}

// The mark's block, two days after the currency's registration and one after its close, all at the same hour.
definition MV_NO_LIVE_MARK_AT() returns mathint = 1795046400;

// An address past the precompiles that is neither the core nor one of its libraries nor the scene's venue stand-in.
definition MV_NO_LIVE_PLAIN(address a) returns bool =
    to_mathint(a) > 65535 && !WF_START_SCENE_CONTRACT(a) && a != _WfStartAycVenue;

// The date, and with the day since the last mark the close's own date.
function mvNoLiveExampleDates(env e, address v) {
    require(to_mathint(e.block.timestamp) == MV_NO_LIVE_MARK_AT(),
        "SCOPE: the mark runs two days after the registration");
    require(e.block.timestamp - ghostWfVenueElapsed[v] == 1794960000,
        "SCOPE: the venue's last mark is the close's own, one day before");
}

// Every address the start names, each a contract or an account of its own, and the currency's id.
function mvNoLiveExampleAddresses(env e, address token, address v) {
    require(to_mathint(_WaterfallMark) > 65535 && to_mathint(_WfStartAirlockLib) > 65535
        && to_mathint(_WfStartAycLib) > 65535 && to_mathint(_WfStartGuarantorLib) > 65535
        && to_mathint(_WfStartMintLib) > 65535 && to_mathint(_WfStartOtcLib) > 65535
        && to_mathint(_WfStartTerminationLib) > 65535 && to_mathint(_WfStartVARQLib) > 65535
        && to_mathint(_WfStartWaterfallLib) > 65535,
        "SCOPE: neither the core nor a library of it sits at a precompile's address");
    require(MV_NO_LIVE_PLAIN(token) && MV_NO_LIVE_PLAIN(v) && MV_NO_LIVE_PLAIN(e.msg.sender),
        "SCOPE: the USDC, the venue and the caller are no precompile and no other contract of the scene");
    require(token != v && e.msg.sender != token && e.msg.sender != v,
        "SCOPE: the USDC, the venue and the caller are three addresses");
    require(_WaterfallMark.currencyAt(0) != to_bytes32(0), "SCOPE: a registered currency's id is not zero");
}

// The values the start above leaves free, for the violated rule alone. Called after setupMvNoLiveGainExample, whose
// books and reads it leaves as they are.
function mvNoLiveExampleWholeRealStart(env e) {
    address v = _WaterfallMark.venueAt(0);
    mvNoLiveExampleDates(e, v);
    mvNoLiveExampleAddresses(e, _WaterfallMark.usdcToken(e), v);
}
