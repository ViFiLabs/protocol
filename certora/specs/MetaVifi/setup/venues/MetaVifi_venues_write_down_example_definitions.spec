// The start of the write-down that needs no raise: one venue silent for six days, on the core's list.

import "../core/MetaVifi_real_registration_definitions.spec";

methods {
    function MetaVifiHarness.pauseMax() external returns (uint256) envfree;
    function MetaVifiHarness.rrMax() external returns (uint256) envfree;
}

// What the Allocator put into the venue, 200,000 USDC, and what the Curator writes it down to, 150,000.
definition MV_WRITE_DOWN_DEPLOYED() returns uint256 = 200000000000;
definition MV_WRITE_DOWN_VALUE() returns uint256 = 150000000000;

// The books after 400,000 USDC of deposits and one registration nobody has traded against.
function mvWriteDownExampleBooks(env e) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated,
        "UNSAFE: one currency registered, and live");
    require(currentContract.currencies[ghostMvCurrencyIdOne].sLossU == 0
        && currentContract.currencies[ghostMvCurrencyIdOne].bLossU == 0, "SCOPE: no loss has cut a claim");
    require(ghostMvAU256 == 309000000000 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: the float those steps leave, the deposits' entry fees of 1,000 USDC, and nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 210000000000,
        "SCOPE: the core's idle USDC, the 410,000 it was paid less the 200,000 it deployed");
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise");
    mvRealGenesisBooks();
}

// The venue on the client's settings: listed alone, silent since a mark found it so six days ago.
function mvWriteDownExampleVenue(env e) {
    address v = _AycVenueA;
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == v && ghostMvAycListed[v]
        && !ghostMvAycClosed[v] && ghostMvAycExemptionSpent,
        "UNSAFE: one venue listed, the first, so its cap skips the ramp");
    require(!ghostMvAycListed[_AycVenueB] && ghostMvAycMarked256[_AycVenueB] == 0,
        "SCOPE: the second venue was never listed and has no watermark");
    // (config: config.toml ayc.exposure_cap, ayc.max_gain_bps, ayc.max_age, ayc.freeze_window)
    require(ghostMvAycParamsExposureCap256[v] == 500000000000 && ghostMvAycParamsMaxGainBps256[v] == 2000
        && ghostMvAycParamsMaxAge256[v] == 2592000 && ghostMvAycParamsFreezeWindow256[v] == 604800,
        "SCOPE: the venue's listing values as the deployment's config sets them, a freeze window of 7 days");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(currentContract.ayc.params[v].readGas == 280000, "SCOPE: the first venue's read cap in the config");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
    require(currentContract.ayc.params[v].writeGas == 690000, "SCOPE: the first venue's withdrawal cap in the config");
    require(ghostMvAycCapRaisedAt256[v] == 1794877200 && ghostMvAycMarked256[v] == MV_WRITE_DOWN_DEPLOYED()
        && currentContract.ayc.roundingReserve == 0 && currentContract.ayc.pendingGain == 0,
        "SCOPE: listed an hour after the registration, its watermark the 200,000 USDC deployed");
    require(ghostMvAycSilentSince256[v] == 1795046400 && e.block.timestamp == 1795568400,
        "SCOPE: the call an hour after the write-down opens, in the last day of the freeze window");
    require(v != _MetaVifi.usdc() && v != _MetaVifi.poolManager() && v != ghostMvOneCurrencyVpammKeyHooks
        && v != ghostMvOneCurrencyVarqKeyHooks, "SCOPE: the venue is a contract of its own");
    uint256 s = _AycVenueA.stateCount();
    require(_AycVenueA.refusesValuationAt(s) && !_AycVenueA.refusesPrincipalAt(s)
        && _AycVenueA.principalAt(s) == MV_WRITE_DOWN_DEPLOYED(),
        "SCOPE: the venue still refuses its value read and reports the principal deployed");
}

// What the registration and the deployment set, which nothing here has changed.
function mvWriteDownExampleRegistration(env e) {
    mvRealPoolKeys();
    mvRealVpammAtGenesis();
    mvRealStablePoolSettings();
    mvRealStablePoolSeed();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealNoRent();
    mvRealClocksNeverStarted(e);
    mvRealNothingOpenWithV4();
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
    require(ghostMvOneCosignedAtOf256 == 0, "SCOPE: nobody has co-signed a close of the currency");
}

// The whole start, and the write-down of that venue to 150,000 USDC.
function setupMvWriteDownExample(env e, address venue, uint256 w) {
    require(venue == _AycVenueA && w == MV_WRITE_DOWN_VALUE(),
        "SCOPE: the venue on the list, written down by a quarter");
    mvWriteDownExampleBooks(e);
    mvWriteDownExampleVenue(e);
    mvWriteDownExampleRegistration(e);
}
