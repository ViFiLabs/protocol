// The start of the dead venue's delisting: a venue lost its whole deposit, a mark booked the loss, and the Curator
// closed it. The fields a registration sets come from the write-down example's file.

import "MetaVifi_venues_write_down_example_definitions.spec";

// What the Allocator put into the venue, 100,000 USDC, which stays its principal after the loss.
definition MV_DEAD_VENUE_PRINCIPAL() returns uint256 = 100000000000;

// The books after 400,000 USDC of deposits, one registration nobody has traded against, and the loss.
function mvDeadVenueBooks(env e) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated,
        "UNSAFE: one currency registered, and live");
    require(currentContract.currencies[ghostMvCurrencyIdOne].sLossU == 0
        && currentContract.currencies[ghostMvCurrencyIdOne].bLossU == 0, "SCOPE: no loss has cut a claim");
    require(ghostMvAU256 == 209000000000 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: the float of 309,000 USDC less the loss of 100,000, the entry fees of 1,000, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 310000000000,
        "SCOPE: the core's idle USDC, the 410,000 it was paid less the 100,000 it deployed");
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise, since the float took it all");
    mvRealGenesisBooks();
}

// The venue on the client's settings: listed alone, marked at zero after the loss, then closed by a cap step to zero.
function mvDeadVenueRow(env e) {
    address v = _AycVenueA;
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == v && ghostMvAycListed[v]
        && ghostMvAycExemptionSpent, "UNSAFE: one venue listed, the first, so its cap skipped the ramp");
    require(!ghostMvAycListed[_AycVenueB] && ghostMvAycMarked256[_AycVenueB] == 0,
        "SCOPE: the second venue was never listed and has no watermark");
    require(ghostMvAycClosed[v] && ghostMvAycParamsExposureCap256[v] == 0,
        "SCOPE: the Curator closed the venue by a cap step to zero");
    // (config: config.toml ayc.max_gain_bps, ayc.max_age, ayc.freeze_window)
    require(ghostMvAycParamsMaxGainBps256[v] == 2000 && ghostMvAycParamsMaxAge256[v] == 2592000
        && ghostMvAycParamsFreezeWindow256[v] == 604800,
        "SCOPE: the venue's listing values as the deployment's config sets them");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(currentContract.ayc.params[v].readGas == 280000, "SCOPE: the first venue's read cap in the config");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
    require(currentContract.ayc.params[v].writeGas == 690000, "SCOPE: the first venue's withdrawal cap in the config");
    require(ghostMvAycCapRaisedAt256[v] == 1794877200 && ghostMvAycSilentSince256[v] == 0
        && e.block.timestamp == 1795568400,
        "SCOPE: listed an hour after the registration, never silent, and delisted eight days later");
    require(ghostMvAycMarked256[v] == 0 && currentContract.ayc.pendingGain == 0,
        "SCOPE: the mark booked the whole loss, so the watermark is zero, and no gain is pending");
    require(currentContract.ayc.roundingBound[v] == 1 && currentContract.ayc.roundingCovered[v]
        && currentContract.ayc.roundingLiability == 1 && currentContract.ayc.roundingReserve == 0,
        "SCOPE: the rounding books a first deposit into one venue leaves, with no reserve");
}

// The venue's answers: it is worth nothing, and its principal is still the deposit.
function mvDeadVenueReads() {
    uint256 s = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesValuationAt(s) && _AycVenueA.valuationAt(s) == 0
        && !_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) == MV_DEAD_VENUE_PRINCIPAL(),
        "SCOPE: the venue answers a zero value and a principal of its 100,000 USDC");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_AycVenueA] == 0, "SCOPE: the adapter holds no idle USDC");
}

// The Curator who calls, and the venue: two addresses of their own.
function mvDeadVenueAddresses(env e) {
    address caller = e.msg.sender;
    address v = _AycVenueA;
    require(mvRealIsItsOwnAddress(caller) && caller != ghostMvKeeper && caller != ghostMvFactory
        && caller != ghostMvVault && caller != _AycVenueA && caller != _AycVenueB,
        "SCOPE: the Curator is an address of its own, none of the core's three roles and no venue");
    require(mvRealIsAPlainAddress(v) && v != _MetaVifi.usdc() && v != _MetaVifi.poolManager()
        && v != ghostMvOneCurrencyVpammKeyHooks && v != ghostMvOneCurrencySsammKeyHooks
        && v != ghostMvOneCurrencyVarqKeyHooks, "SCOPE: the venue is a contract of its own");
}

// The whole start, before the Curator delists the venue.
function setupMvDeadVenueExample(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvDeadVenueBooks(e);
    mvDeadVenueRow(e);
    mvDeadVenueReads();
    mvDeadVenueAddresses(e);
    mvWriteDownExampleRegistration(e);
}
