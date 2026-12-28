// The start of the example where one claim draws the whole float, for the spec that imports this file.

import "MetaVifi_real_registration_definitions.spec";

methods {
    // SAFE: while idle USDC covers the amount, as required below, the code's top-up returns 0 and calls no venue
    function WaterfallLib._deliverable(address usdc, DataTypes.AycRegistry storage, mapping(address => uint256) storage,
        uint256 amount) internal returns (uint256) => mvWholeFloatDeliverableCVL(usdc, amount);
}

function mvWholeFloatDeliverableCVL(address usdc, uint256 amount) returns uint256 {
    require(balanceOfERC20CVL(usdc, currentContract) >= amount,
        "SAFE: the start's 310,000 USDC of idle cover the draw, which is at most the claim of 308,726.25");
    return 0;
}

// The claim, which is the whole float: shares worth 309,500 USDC less the 0.25% exit fee, in raw USDC units.
definition MV_WHOLE_FLOAT_CLAIM() returns uint256 = 308726250000;

// What the Allocator put into the venue, in raw USDC units.
definition MV_WHOLE_FLOAT_DEPLOYED() returns uint256 = 100000000000;

// The one venue, open and never silent, on the settings the deployment lists its first venue with.
function mvWholeFloatExampleVenue(address v) {
    require(ghostMvAycVenuesLength == 1 && ghostMvAycListed[v] && !ghostMvAycClosed[v], "SCOPE: one open venue listed");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(currentContract.ayc.params[v].readGas == 280000, "SCOPE: the first venue's read cap in the config");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
    require(currentContract.ayc.params[v].writeGas == 690000, "SCOPE: the first venue's withdrawal cap in the config");
    // (config: config.toml ayc.max_age, ayc.freeze_window, ayc.exposure_cap)
    require(ghostMvAycParamsMaxAge256[v] == 2592000 && ghostMvAycParamsFreezeWindow256[v] == 604800
        && ghostMvAycParamsExposureCap256[v] == 500000000000,
        "SCOPE: a price age of 30 days, a freeze window of 7 days and a cap of 500,000 USDC, as the config sets");
    require(ghostMvAycSilentSince256[v] == 0, "SCOPE: no mark has seen the venue silent");
    require(currentContract.ayc.roundingReserve == 0 && currentContract.ayc.pendingGain == 0,
        "SCOPE: the rounding reserve after a first deposit into one venue, and no pending gain");
}

// The books after the settlement: the claim takes the whole float, and the exit fee has taken what was left of it.
function mvWholeFloatExampleBooks(address v) {
    require(ghostMvAU256 == MV_WHOLE_FLOAT_CLAIM() && ghostMvAResU256 == MV_WHOLE_FLOAT_CLAIM(),
        "SCOPE: the float is 308,726.25 USDC, all of it reserved for one settled claim");
    require(ghostMvTU256 == 1273750000, "SCOPE: 1,000 USDC of entry fee and 273.75 of the exit fee are booked");
    require(!ghostMvOneCurrencyTerminated && ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: one live currency with the 100,000 USDC of escrow its registration leaves, and no other book");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 310000000000,
        "SCOPE: the core's idle USDC at 310,000");
    require(ghostMvAycMarked256[v] == MV_WHOLE_FLOAT_DEPLOYED(),
        "SCOPE: the settlement's mark left the venue at the 100,000 USDC the Allocator deployed");
}

// The draw's reads: since the mark the venue's quote has fallen by one raw unit.
function mvWholeFloatExampleReads(env e, address v) {
    // valuationInUSDC(), priceUpdatedAt() and principal()
    require(ghostWfVenueAnswers[v][to_bytes4(0xd3f6ed0f)] && ghostWfVenueAnswers[v][to_bytes4(0xb11c4eec)]
        && ghostWfVenueAnswers[v][to_bytes4(0xba5d3078)], "SCOPE: the venue answers every read");
    require(ghostWfVenueValue[v] == 99999999999 && ghostWfVenuePriceTime[v] == e.block.timestamp,
        "SCOPE: the venue's quote has lost one raw unit to rounding, and its price is fresh");
    require(ghostWfVenuePrincipal[v] == MV_WHOLE_FLOAT_DEPLOYED(), "SCOPE: the principal is the deposit");
}

// The currency as its registration left it: neither the deployment into the venue nor the settlement trades it.
function mvWholeFloatExampleCurrency(env e) {
    mvRealPoolKeys();
    mvRealVpammAtGenesis();
    mvRealNothingOpenWithV4();
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealGenesisBooks();
    mvRealStablePoolSettings();
    mvRealStablePoolSeed();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    mvRealNoRent();
    mvRealClocksNeverStarted(e);
    require(ghostMvOneCosignedAtOf256 == 0, "SCOPE: governance co-signed no termination");
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
}

// The scene's setup, its valid state and the core's start, then the example's own figures.
function setupMvWholeFloatExample(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiInvariants(e);
    requireMvAdmittedStart(e);
    require(ghostMvPausedUntil256 <= e.block.timestamp, "SCOPE: no global pause, or the vault's redeem would refuse");
    mvWholeFloatExampleCurrency(e);
    address v = ghostMvAycVenuesElements[0];
    mvWholeFloatExampleVenue(v);
    mvWholeFloatExampleBooks(v);
    mvWholeFloatExampleReads(e, v);
}
