// NGN an hour after the Allocator spent its whole daily defend cap, with 5,000 USDC left in the currency's hub.

import "MetaVifi_real_registration_definitions.spec";

// The second push of the window, 4,000 USDC in 6 decimals.
definition MV_SPENT_CAP_PUSH() returns uint256 = 4000000000;

// What the Allocator has moved from the hub into the escrow in this window, its whole cap of 35,000 USDC.
definition MV_SPENT_CAP_SPENT() returns mathint = 35000000000;

// NGN, live, and the governance caller. Its settings come from mvSpentCapRegistration.
function mvSpentCapCurrency(env e, bytes32 id) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated && id == ghostMvCurrencyIdOne,
        "UNSAFE: one currency registered, and live");
    address caller = e.msg.sender;
    require(mvRealIsItsOwnAddress(caller) && caller != ghostMvKeeper && caller != ghostMvFactory
        && caller != ghostMvVault, "SCOPE: the caller is an address of its own, none of the core's three roles");
}

// The books after three deposits of 50,000 USDC, the registration, a push of 40,000 and a spend of 35,000.
function mvSpentCapBooks() {
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvOneCurrencySU256 == 135000000000 && ghostMvOneCurrencyHU256 == 5000000000
        && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow of 100,000 USDC and the 35,000 spent into it, 5,000 left in the hub, no fee or rent yet");
    require(ghostMvAU256 == 19625000000 && ghostMvTU256 == 375000000 && ghostMvAResU256 == 0,
        "SCOPE: the float those steps leave and the deposits' entry fees of 375 USDC, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 160000000000,
        "SCOPE: the core's idle USDC is the sum of its books");
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "SCOPE: the supplies the registration mints, a supply ratio of 1329");
    require(ghostMvOneCurrencyXR256 == 49999999999999999978180
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: untraded pooled and parked books near genesis, v4's rounding kept, not the code's");
    address pm = _MetaVifi.poolManager();
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820
        && ghostERC20Balances128[ft][pm] == 3322499999999999999999996
        && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the core holds the parked tokens, the PoolManager the two legs of the vpAMM");
    require(ghostMvAycVenuesLength == 0, "UNSAFE: no venue listed, as the Base deployment's approved list is empty");
}

// The two pools near genesis, v4's rounding kept, which the vault's value and so the push's limit read.
function mvSpentCapPools() {
    mvRealVpammAtGenesis();
    mvRealStablePoolSeed();
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
}

// The defend window the spend opened an hour ago, with the whole cap spent in it.
function mvSpentCapWindow(env e) {
    require(ghostMvOneDefendWindowStartOf256 == 1794960000 && e.block.timestamp == 1794963600,
        "SCOPE: the call one hour into the window of one day");
    require(ghostMvOneDefendSpentOf256 == MV_SPENT_CAP_SPENT(),
        "SCOPE: the Allocator has spent 25% of the 140,000 USDC the four books held, its whole cap");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
}

// What the registration and the deployment set.
function mvSpentCapRegistration(env e) {
    mvRealPoolKeys();
    mvRealStablePoolSettings();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealNoRent();
    mvRealNothingOpenWithV4();
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    dbOneCurrencyClockState(e);
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
    require(ghostMvOneCosignedAtOf256 == 0, "SCOPE: nobody has co-signed a close of the currency");
}

// The whole start.
function setupMvHubPushAfterASpentCap(env e, bytes32 id) {
    SETUP_MV(e, e);
    mvSpentCapCurrency(e, id);
    mvSpentCapBooks();
    mvSpentCapPools();
    mvSpentCapWindow(e);
    mvSpentCapRegistration(e);
}
