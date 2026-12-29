// The start of the written-down venue's example, which its spec imports: the Curator wrote a silent venue down, and at
// the next mark the venue answers again. The books are those the core's own steps leave from its first deposit on.

import "MetaVifi_waterfall_slice_no_live_gain_reserve_definitions.spec";
import "MetaVifi_waterfall_slice_admitted_start_definitions.spec";
import "MetaVifi_waterfall_slice_venue_clock_definitions.spec";

// What the Allocator put into the venue and what it is worth again, 100,000 USDC.
definition MV_WRITTEN_DOWN_FROM() returns uint256 = 100000000000;

// What the Curator wrote it down to, 40,000 USDC.
definition MV_WRITTEN_DOWN_TO() returns uint256 = 40000000000;

// The vault's float: 309,000 USDC after 400,000 of deposits and one registration, less the 60,000 written down.
definition MV_WRITTEN_DOWN_FLOAT() returns uint256 = 249000000000;

// The manager's fee book, the 0.25% entry fee of those deposits.
definition MV_WRITTEN_DOWN_FEES() returns uint256 = 1000000000;

// The 383.561643 USDC one mark books, seven days at 20% a year on the principal of 100,000.
definition MV_WRITTEN_DOWN_WEEK() returns uint256 = 383561643;

// The time a mark found the venue silent, 47 hours after the deposit and two days after the registration.
definition MV_WRITTEN_DOWN_SILENT_AT() returns mathint = 1795046400;

// The deposit, which starts the venue's gain clock, an hour after the registration.
definition MV_WRITTEN_DOWN_DEPOSIT_AT() returns mathint = 1794877200;

// The mark, a week after a write-down made an hour past the end of the freeze window.
definition MV_WRITTEN_DOWN_MARK_AT() returns mathint = 1796259600;

// The one venue: open, still stamped silent, on the settings the deployment lists its first venue with.
function mvWrittenDownExampleVenue(address v) {
    require(_WaterfallMark.venueCount() == 1, "UNSAFE: one venue listed");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(currentContract.ayc.params[v].readGas == 280000, "SCOPE: the first venue's read cap in the config");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
    require(currentContract.ayc.params[v].writeGas == 690000, "SCOPE: the first venue's withdrawal cap in the config");
    // (config: config.toml ayc.max_age, ayc.max_gain_rate_bps, ayc.exposure_cap)
    require(currentContract.ayc.params[v].maxAge == 2592000 && currentContract.ayc.params[v].maxGainRateBps == 2000
        && currentContract.ayc.params[v].exposureCap == 500000000000,
        "SCOPE: a price age of 30 days, a gain rate of 20% a year and a cap of 500,000 USDC, as the config sets");
    require(to_mathint(currentContract.ayc.silentSince[v]) == MV_WRITTEN_DOWN_SILENT_AT(),
        "SCOPE: the silence stamped 47 hours after the deposit, which a write-down leaves in place");
    require(currentContract.ayc.roundingReserve == 0 && currentContract.ayc.pendingGain == 0,
        "SCOPE: the rounding reserve after a first deposit into one venue, and no pending gain");
}

// The books after the write-down: one live currency nobody has traded, and the loss taken from the float.
function mvWrittenDownExampleBooks(address token, address v) {
    require(_WaterfallMark.currencyCount() == 1, "UNSAFE: one currency registered, the deployment's count");
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    require(!_WaterfallMark.isTerminated(c0), "SCOPE: the currency is live");
    require(_WaterfallMark.escrowOf(c0) == 100000000000 && _WaterfallMark.hubOf(c0) == 0
        && _WaterfallMark.vaultFeeOf(c0) == 0 && _WaterfallMark.rentOf(c0) == 0,
        "SCOPE: the escrow of 100,000 USDC a registration leaves, and no other book of the currency");
    require(ghostWfTokenBalance[token][_WaterfallMark] == 310000000000,
        "SCOPE: the core's idle USDC, the 410,000 it was paid less the 100,000 it deployed");
    require(_WaterfallMark.watermarkOf(v) == MV_WRITTEN_DOWN_TO(),
        "SCOPE: the venue's watermark at the value the Curator wrote");
}

// The mark's reads: the venue answers again, at its whole value and a fresh price.
function mvWrittenDownExampleReads(env e, address v) {
    // valuationInUSDC(), priceUpdatedAt() and principal()
    require(ghostWfVenueAnswers[v][to_bytes4(0xd3f6ed0f)] && ghostWfVenueAnswers[v][to_bytes4(0xb11c4eec)]
        && ghostWfVenueAnswers[v][to_bytes4(0xba5d3078)], "SCOPE: the venue answers every read again");
    require(ghostWfVenueValue[v] == MV_WRITTEN_DOWN_FROM() && ghostWfVenuePriceTime[v] == e.block.timestamp,
        "SCOPE: the venue is worth its whole deposit, at a fresh price");
    require(ghostWfVenuePrincipal[v] == MV_WRITTEN_DOWN_FROM(),
        "SCOPE: the principal is the deposit, which a write-down does not touch");
    require(to_mathint(e.block.timestamp) == MV_WRITTEN_DOWN_MARK_AT()
        && ghostWfVenueElapsed[v] == MV_WRITTEN_DOWN_MARK_AT() - MV_WRITTEN_DOWN_DEPOSIT_AT(),
        "SCOPE: sixteen days since the deposit, and no mark has read the venue in between");
}

// Every address the start names, each a contract or an account of its own.
function mvWrittenDownExampleAddresses(env e, address token, address v) {
    address caller = e.msg.sender;
    require(to_mathint(_WfStartAirlockLib) > 65535 && to_mathint(_WfStartAycLib) > 65535
        && to_mathint(_WfStartGuarantorLib) > 65535 && to_mathint(_WfStartMintLib) > 65535
        && to_mathint(_WfStartOtcLib) > 65535 && to_mathint(_WfStartTerminationLib) > 65535
        && to_mathint(_WfStartVARQLib) > 65535 && to_mathint(_WfStartWaterfallLib) > 65535
        && to_mathint(_WaterfallMark) > 65535,
        "SCOPE: neither the core nor a library of it sits at a precompile's address");
    require(to_mathint(token) > 65535 && to_mathint(v) > 65535 && to_mathint(caller) > 65535,
        "SCOPE: the USDC, the venue and the caller are no precompile");
    require(v != token && caller != token && caller != v && !WF_START_SCENE_CONTRACT(caller),
        "SCOPE: the venue, the USDC and the caller are three addresses, and the caller is no contract of the core");
}

function setupMvWrittenDownVenueExample(env e) {
    setupEnv(e);
    require(e.msg.value == 0, "SCOPE: a mark takes no ether");
    address token = _WaterfallMark.usdcToken(e);
    requireWfStartAsHeld(token);
    address v = _WaterfallMark.venueAt(0);
    mvWrittenDownExampleVenue(v);
    mvWrittenDownExampleBooks(token, v);
    mvWrittenDownExampleReads(e, v);
    mvWrittenDownExampleAddresses(e, token, v);
}
