// The one start of the two retirements' point rules: one live currency, and two closed venues whose dust reads zero.

import "../currency/MetaVifi_round_trip_real_registration_definitions.spec";

// The core's idle dollars, 410,000 USDC less the 2 raw units each venue took.
definition MV_TWO_DUST_IDLE() returns mathint = 409999999996;

// The vault's float: 309,000 USDC less 1 raw unit for each deposit's rounding and 1 for the rounding reserve.
definition MV_TWO_DUST_FLOAT() returns mathint = 308999999997;

// The books: 400,000 USDC deposited at the 0.25% entry fee, then one currency registered with 100,000 USDC, 90,000 of
// it from the float.
function mvTwoDustBooks() {
    require(ghostMvAU256 == MV_TWO_DUST_FLOAT() && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: the float and the manager's fees after the deposits, the registration and the two venue deposits");
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated, "UNSAFE: one live currency");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0 && ghostMvOneCurrencyQU256 == 0
        && ghostMvOneCurrencyBU256 == 0, "SCOPE: the currency's dollar books as its registration leaves them");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == MV_TWO_DUST_IDLE(),
        "SCOPE: the core's idle USDC after the two venue deposits");
}

// The registry: two venues listed, each given 2 raw units it valued at 1, then closed by a cap step to zero.
function mvTwoDustVenues() {
    require(ghostMvAycVenuesLength == 2 && ghostMvAycVenuesElements[0] == _AycVenueA
        && ghostMvAycVenuesElements[1] == _AycVenueB, "SCOPE: the registry lists the two venues");
    require(ghostMvAycListed[_AycVenueA] && ghostMvAycListed[_AycVenueB]
        && ghostMvAycClosed[_AycVenueA] && ghostMvAycClosed[_AycVenueB]
        && ghostMvAycParamsExposureCap256[_AycVenueA] == 0 && ghostMvAycParamsExposureCap256[_AycVenueB] == 0,
        "SCOPE: both venues listed and closed");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
        && currentContract.ayc.params[_AycVenueB].readGas == 280000,
        "SCOPE: both venues on the read cap the deployment's config gives its Morpho vault");
    require(ghostMvAycMarked256[_AycVenueA] == 1 && ghostMvAycMarked256[_AycVenueB] == 1,
        "SCOPE: each venue marked at the 1 raw unit its deposit was worth");
    require(currentContract.ayc.roundingBound[_AycVenueA] == 1 && currentContract.ayc.roundingBound[_AycVenueB] == 1
        && currentContract.ayc.roundingCovered[_AycVenueA] && currentContract.ayc.roundingCovered[_AycVenueB]
        && currentContract.ayc.roundingLiability == 2 && currentContract.ayc.roundingReserve == 1,
        "SCOPE: the rounding books the two first deposits leave, a reserve of 1 raw unit");
}

// The venues' reads: each has lost more than half of its dust since, so it is worth no whole raw unit.
function mvTwoDustReads() {
    uint256 sA = _AycVenueA.stateCount();
    uint256 sB = _AycVenueB.stateCount();
    require(!_AycVenueA.refusesValuationAt(sA) && _AycVenueA.valuationAt(sA) == 0
        && !_AycVenueA.refusesPrincipalAt(sA) && _AycVenueA.principalAt(sA) == 2,
        "SCOPE: venue A answers a zero value and a basis of its 2 raw units");
    require(!_AycVenueB.refusesValuationAt(sB) && _AycVenueB.valuationAt(sB) == 0
        && !_AycVenueB.refusesPrincipalAt(sB) && _AycVenueB.principalAt(sB) == 2,
        "SCOPE: venue B answers a zero value and a basis of its 2 raw units");
}

// The rest of a real registration, one rate update after it, which no retirement reads: its parameters and pools, the
// token books, the clocks, and the core's roles, hooks and tokens apart, the caller included.
function mvTwoDustRealRegistration(env e) {
    mvTripParameters(e, ghostMvCurrencyIdOne);
    mvTripPools();
    mvTripPinTheRestOfTheRegistration(e);
    dbOneCurrencyRegistration(_MetaVifi.usdc(), _MetaVifi.poolManager());
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    dbOneCurrencyClockState(e);
    require(ghostMvOneCurrencyXR256 == 49999999999999999978180 && ghostMvOneCurrencyZR256 == 21820
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004
        && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 66450000000000000000000000
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 50000000000000000000000,
        "SCOPE: the supplies a registration mints; the token books with v4's rounding kept");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
    require(currentContract.ayc.params[_AycVenueA].writeGas == 690000
        // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
        && currentContract.ayc.params[_AycVenueB].writeGas == 690000,
        "SCOPE: both venues on the write cap the deployment's config gives its Morpho vault");
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
}

function setupMvTwoRetirementsPoint(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvTwoDustBooks();
    mvTwoDustVenues();
    mvTwoDustReads();
    mvTwoDustRealRegistration(e);
}

// The dollars the core owes in its books: the float, the manager's fees and the one currency's four dollar books.
definition MV_TWO_DUST_OWED() returns mathint = ghostMvAU256 + ghostMvTU256
    + ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;
