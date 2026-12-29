// NGN a day after its registration, nobody having traded, in a vault of two deposits. One start for several examples.

import "MetaVifi_real_whole_start_no_factory_definitions.spec";

// ==================== Definitions ====================

// The call's block, one day after the registration.
definition MV_YESTERDAY_CALL_AT() returns mathint = 1794960000;

// The currency as its registration left it.
function mvYesterdayCurrency(env e) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated,
        "SCOPE: the start has one registered currency, not closed");
    mvRealPoolKeys();
    mvRealVpammAtGenesis();
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    mvRealNothingOpenWithV4();
    setupPoolManagerUnlocked(_MetaVifi.poolManager());
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealGenesisBooks();
    require(ghostMvOneCurrencyLockedD256 == 0, "SCOPE: no closing rate, as the currency was never closed");
    require(MV_HELD_ONLY_BY(ghostMvOneCurrencyRt, _MetaVifi, _MetaVifi.poolManager()),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    mvRealStablePoolSettings();
    mvRealStablePoolSeed();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    mvRealNoRent();
}

// The vault's books after two deposits of 50,000 USDC, each at the 0.25% entry fee, and the registration's draw.
function mvYesterdayVaultBooks(env e) {
    require(ghostMvAU256 == 9750000000 && ghostMvTU256 == 250000000 && ghostMvAResU256 == 0,
        "SCOPE: the float and the manager's fees of the two deposits, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 110000000000,
        "SCOPE: the core's idle USDC is the escrow, the float and the manager's fees");
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The clocks: theta never under its floor, no defend and no co-sign. The protocol's pause ends at pausedUntil, zero
// where nobody ever paused.
function mvYesterdayClocks(env e, mathint pausedUntil) {
    require(to_mathint(e.block.timestamp) == MV_YESTERDAY_CALL_AT(),
        "SCOPE: the call comes one day after the registration");
    dbOneCurrencyClockState(e);
    require(ghostMvPausedUntil256 == pausedUntil && ghostMvPausedUntilOfZero256 == pausedUntil
        && ghostMvOnePausedUntilOf256 == 0, "SCOPE: the protocol's pause at one deadline, the currency's never set");
    require(ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0
        && ghostMvOneCosignedAtOf256 == 0, "SCOPE: no defend window or spend yet, and no co-signed termination");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
}

// No venue was ever listed, so both rows the scene holds are empty.
function mvYesterdayVenues() {
    require(ghostMvAycVenuesLength == 0, "SCOPE: the start has an empty venue list, as the Base deployment does");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycParamsExposureCap256[ghostMvVenueOne] == 0 && ghostMvAycParamsExposureCap256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxGainBps256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxGainBps256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxAge256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxAge256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueOne] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueTwo] == 0
        && ghostMvAycSilentSince256[ghostMvVenueOne] == 0 && ghostMvAycSilentSince256[ghostMvVenueTwo] == 0
        && ghostMvAycCapRaisedAt256[ghostMvVenueOne] == 0 && ghostMvAycCapRaisedAt256[ghostMvVenueTwo] == 0
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the scene's two venue rows empty, neither ever listed");
}

// The whole start, but for who calls.
function setupMvRegisteredYesterday(env e, mathint pausedUntil) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvYesterdayCurrency(e);
    mvYesterdayVaultBooks(e);
    mvYesterdayClocks(e, pausedUntil);
    mvYesterdayVenues();
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    mvRealWholeStartNoFactory(false);
    require(to_mathint(_DbAirlockLib) > 65535 && to_mathint(_DbAycLib) > 65535
        && to_mathint(_DbGuarantorLib) > 65535 && to_mathint(_DbMintLib) > 65535
        && to_mathint(_DbOtcLib) > 65535 && to_mathint(_DbTerminationLib) > 65535
        && to_mathint(_DbVARQLib) > 65535 && to_mathint(_DbWaterfallLib) > 65535,
        "SCOPE: no library of the core sits at a precompile's address");
    require(e.msg.value == 0, "SAFE: the call takes no ether");
}
