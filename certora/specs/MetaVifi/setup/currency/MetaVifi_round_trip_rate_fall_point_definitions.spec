// The rate rise point's currency with a rate update 10% down, one caller holding 50,500 USDC, and v4's answers.

import "MetaVifi_round_trip_rate_rise_point_definitions.spec";

// The USDC the caller spends, 50,500 USDC in 6 decimals.
definition MV_TRIP_FALL_USDC_IN() returns mathint = 50500000000;

// The USDC the caller gets back, 50,563.431523 USDC, both 0.2% fees taken.
definition MV_TRIP_FALL_USDC_OUT() returns mathint = 50563431523;

// The fiat tokens v4 gives for the 55,954.555555555555550000 redemption tokens the purchase mints.
definition MV_TRIP_FALL_FIAT_FROM_SALE() returns mathint = 1754610831582932305283387;

// The fiat tokens v4 takes for the 50,664.761046 redemption tokens the exit buys.
definition MV_TRIP_FALL_FIAT_FOR_BUYBACK() returns mathint = 1436734044123343465352750;

// The parameters the deployment's config gives the currency, and a rate 10% below genesis, live for one second.
function mvTripFallParameters(env e, bytes32 id) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated && id == ghostMvCurrencyIdOne,
        "UNSAFE: the one live currency");
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: no fee or rent booked yet, as a registration leaves them");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0
        && ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0,
        "SCOPE: the OTC desk never set, so no fill");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer, currency.8453.premium,
    // zk_oracle.genesis_rate)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the deployment's genesis fields, which GenesisMath.construct and the registration's draw admit");
    // (config: config/ngn.config.toml -, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id] == 1196100000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][id] == 1794873600
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][id] == 259200 && e.block.timestamp == 1794873601,
        "SCOPE: a rate 10% below the genesis rate, the config's widest step, live one second before the trades");
}

// The core's open balance with v4 before a trade: v4 closes no lock while one is left open.
function mvTripFallNothingOpenWithV4() {
    address pm = _MetaVifi.poolManager();
    require(ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyFt] == 0
        && ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyRt] == 0,
        "SCOPE: the core owes the PoolManager nothing and is owed nothing, as every earlier call leaves it");
}

// The whole start: the state above and one caller with 50,500 USDC and no fiat tokens, who pays and is paid.
function setupMvRoundTripAfterARateFall(env e, bytes32 id, bytes data) {
    setupMetaVifiValidState(e);
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    mvTripFallParameters(e, id);
    mvTripBooks();
    mvTripPools();
    mvTripSurroundings(e);
    setupPoolManagerUnlocked(pm);
    mvTripFallNothingOpenWithV4();
    require(e.msg.sender != _MetaVifi && e.msg.sender != pm && e.msg.sender != ghostMvOneCurrencyFt
        && e.msg.sender != ghostMvOneCurrencyRt && e.msg.sender != usdc,
        "SCOPE: a caller outside the protocol");
    require(ghostERC20Balances128[usdc][e.msg.sender] == MV_TRIP_FALL_USDC_IN()
        && ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == 0,
        "SCOPE: the caller holds the 50,500 USDC it spends and no fiat tokens");
    require(data.length == 0, "UNSAFE: no callback data");
}

// v4's answer to the purchase's sale on the pool above, in two of its price steps.
function mvTripFallPoolAnswersTheSale() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = mvTripPoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 304773671324462744067513923226
        && ghostPoolManagerTick[pm][pid] == 26946
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the sale, the liquidity unchanged");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][pm] == MV_TRIP_POOL_FIAT() - MV_TRIP_FALL_FIAT_FROM_SALE(),
        "TRUSTED: v4 pays the fiat tokens its curve gives for the sale");
}

// v4's answer to the exit's purchase on the pool the sale leaves, in two of its price steps.
function mvTripFallPoolAnswersTheBuyback() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = mvTripPoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 584052792683783045109925816817
        && ghostPoolManagerTick[pm][pid] == 39955
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the purchase, the liquidity unchanged");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][pm]
        == MV_TRIP_POOL_FIAT() - MV_TRIP_FALL_FIAT_FROM_SALE() + MV_TRIP_FALL_FIAT_FOR_BUYBACK(),
        "TRUSTED: v4 charges the fiat tokens its curve asks for the purchase");
}
