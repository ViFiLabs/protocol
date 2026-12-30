// The state between the two trades after a rate fall: the purchase is proved to leave it, the sale starts from it.

import "MetaVifi_round_trip_rate_fall_point_definitions.spec";

// The fiat tokens the purchase gives: 60,282,243.9 minted and the vpAMM's own.
definition MV_TRIP_FALL_FIAT_BOUGHT() returns mathint = 62036854731582932305283387;

// The parameters and the rate of the start, which the purchase keeps.
function mvTripFallParametersHold(env e, bytes32 id) returns bool {
    return ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated && id == ghostMvCurrencyIdOne
        && ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000
        && ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0
        && ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0
        && ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000
        && ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id] == 1196100000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][id] == 1794873600
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][id] == 259200 && e.block.timestamp == 1794873601;
}

// The dollar books, the redemption and parked books and the clocks after the purchase.
function mvTripFallBooksAfterThePurchase() returns bool {
    return ghostMvOneCurrencySU256 == 150399000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 101000000 && ghostMvOneCurrencyBU256 == 0
        && ghostMvOneCurrencyXR256 == 105954555555555555528180
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820
        && ghostMvAU256 == 9750000000 && ghostMvTU256 == 250000000 && ghostMvAResU256 == 0
        && ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0
        && ghostMvOneCosignedAtOf256 == 0 && ghostMvOneDefendWindowStartOf256 == 0
        && ghostMvOneDefendSpentOf256 == 0
        && !ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0;
}

// The token supplies and who holds them after the purchase.
function mvTripFallTokensAfterThePurchase(address caller) returns bool {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    return ghostERC20TotalSupply256[ft] == 126732243900000000000000000
        && ghostERC20TotalSupply256[rt] == 105954555555555555550000
        && ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820
        && ghostERC20Balances128[rt][pm] == 105954555555555555528180
        && ghostERC20Balances128[ft][pm] == MV_TRIP_POOL_FIAT() - MV_TRIP_FALL_FIAT_FROM_SALE()
        && MV_HELD_ONLY_BY(rt, _MetaVifi, pm)
        && ghostERC20Balances128[usdc][_MetaVifi] == 160500000000
        && ghostERC20Balances128[usdc][caller] == 0
        && ghostERC20Balances128[ft][caller] == MV_TRIP_FALL_FIAT_BOUGHT();
}

// The two pools after the purchase: the vpAMM where v4 leaves it, the ssAMM as the Issuer seeded it.
function mvTripFallPoolsAfterThePurchase() returns bool {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    bytes32 pid = mvTripPoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    return ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0
        && ghostPoolManagerSqrtPriceX96[pm][pid] == 304773671324462744067513923226
        && ghostPoolManagerTick[pm][pid] == 26946
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319
        && ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == 13954500000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 27909000000000000000000000
        && ghostVpammReserve0128[ghostMvOneCurrencyVpammKeyHooks][pid] == 105954555555555555528180
        && ghostVpammReserve1128[ghostMvOneCurrencyVpammKeyHooks][pid] == 1567889168417067694716609
        && ghostVpammLastPrice0128[ghostMvOneCurrencyVpammKeyHooks][pid] == 0
        && ghostVpammLastPrice1128[ghostMvOneCurrencyVpammKeyHooks][pid] == 0;
}

// The sale's start: the deployment's surroundings and the state the purchase leaves.
function setupMvSaleAfterARateFall(env e, bytes32 id, bytes data) {
    setupMetaVifiValidState(e);
    address pm = _MetaVifi.poolManager();
    mvTripSurroundings(e);
    setupPoolManagerUnlocked(pm);
    mvTripFallNothingOpenWithV4();
    require(e.msg.sender != _MetaVifi && e.msg.sender != pm && e.msg.sender != ghostMvOneCurrencyFt
        && e.msg.sender != ghostMvOneCurrencyRt && e.msg.sender != _MetaVifi.usdc(),
        "SCOPE: a caller outside the protocol");
    require(data.length == 0, "UNSAFE: no callback data");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    env eG;
    uint256 seedD = readDSsAMMMathCVL(13954500000000000000000000, 13954500000000000000000000,
        require_uint256(ghostSsCvlAmplification256[ghostMvOneCurrencySsammKeyHooks]));
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000 && _MetaVifi.genesisDOfView(eG, ghostMvCurrencyIdOne) == seedD,
        "SCOPE: the theta floor of 0.1 over the seed's D, as the deployment's config sets");
    require(mvTripFallParametersHold(e, id) && mvTripFallBooksAfterThePurchase()
        && mvTripFallTokensAfterThePurchase(e.msg.sender) && mvTripFallPoolsAfterThePurchase(),
        "PROVED: hlMvBuyingFiatAfterARateFallLeavesExactlyTheComputedBooks");
}
