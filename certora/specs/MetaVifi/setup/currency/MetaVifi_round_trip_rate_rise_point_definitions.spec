// A currency near its registration, v4's rounding kept, one rate update 5% up, a caller with 1,000 USDC, v4's answers.

import "../../MetaVifi_state/MetaVifi_valid_state.spec";
import "../core/MetaVifi_solo.spec";
import "../core/MetaVifi_cw3.spec";
import "../core/MetaVifi_baseline_cuts.spec";
import "../core/MetaVifi_deployment_bounds.spec";

// The USDC the caller spends, 1,000 USDC in 6 decimals.
definition MV_TRIP_USDC_IN() returns mathint = 1000000000;

// The USDC the caller gets back, 1,039.273789 USDC, both 0.2% fees taken.
definition MV_TRIP_USDC_OUT() returns mathint = 1039273789;

// The fiat tokens in the vpAMM near genesis: v4's figure, 4 raw units under the 3,322,500e18 the code pools.
definition MV_TRIP_POOL_FIAT() returns mathint = 3322499999999999999999996;

// The fiat tokens v4 gives for the redemption tokens the purchase mints.
definition MV_TRIP_FIAT_FROM_SALE() returns mathint = 61980915174399042894059;

// The fiat tokens v4 takes for the 1,041.356503 redemption tokens the exit buys.
definition MV_TRIP_FIAT_FOR_BUYBACK() returns mathint = 68030908447194157118238;

// The v4 id of the currency's vpAMM pool.
function mvTripPoolId() returns bytes32 {
    return ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
}

// The parameters the deployment's config gives the currency, and a rate 5% above genesis, live for one second.
function mvTripParameters(env e, bytes32 id) {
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
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id] == 1395450000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][id] == 1794873600
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][id] == 259200 && e.block.timestamp == 1794873601,
        "SCOPE: a rate 5% above the genesis rate, inside the config's 10% band, live one second before the trades");
}

// The books near what a registration paid from two vault deposits of 50,000 USDC leaves, v4's rounding kept.
function mvTripBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "UNSAFE: the supplies the genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyXR256 == 49999999999999999978180,
        "UNSAFE: the escrow and hub a registration leaves; the pooled redemption book with v4's rounding");
    require(ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "UNSAFE: the parked books with v4's rounding kept; the code's registration parks no RT");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820,
        "SCOPE: the core holds the parked fiat and the parked RT, no more");
    require(ghostERC20Balances128[rt][pm] == 49999999999999999978180
        && ghostERC20Balances128[ft][pm] == MV_TRIP_POOL_FIAT(),
        "SCOPE: the PoolManager holds the two vpAMM legs at v4's residue, not the code's genesis legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostMvAU256 == 9750000000 && ghostMvTU256 == 250000000 && ghostMvAResU256 == 0,
        "UNSAFE: the vault float two deposits of 50,000 USDC and the registration leave, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 110000000000,
        "SCOPE: the core's idle USDC is the escrow, the float and the manager's fees");
}

// The vpAMM pool at the premium, its legs with v4's rounding kept, and the ssAMM at the Issuer's seed.
function mvTripPools() {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    bytes32 pid = mvTripPoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerTick[pm][pid] == 41966
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319,
        "SCOPE: the core's full-range vpAMM position at the premium, the pool's only liquidity");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == 13954500000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 27909000000000000000000000,
        "SCOPE: the ssAMM at the Issuer's genesis seed, the FT sorted first, both legs at par");
    env eG;
    uint256 seedD = readDSsAMMMathCVL(13954500000000000000000000, 13954500000000000000000000,
        require_uint256(ghostSsCvlAmplification256[ssHook]));
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000 && _MetaVifi.genesisDOfView(eG, ghostMvCurrencyIdOne) == seedD,
        "SCOPE: the theta floor of 0.1 over the seed's D, as the deployment's config sets");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 49999999999999999978180, 3322499999999999999999996);
}

// The clocks, venues and constructor values of a new deployment.
function mvTripSurroundings(env e) {
    dbOneCurrencyRegistration(_MetaVifi.usdc(), _MetaVifi.poolManager());
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    dbOneCurrencyClockState(e);
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneCosignedAtOf256 == 0 && ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no co-sign, no defend window and no defend spend yet");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    require(ghostMvAycVenuesLength == 0, "UNSAFE: no venue listed, as the Base deployment's approved list is empty");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The core's open balance with v4 before a trade: v4 closes no lock while one is left open.
function mvTripNothingOpenWithV4() {
    address pm = _MetaVifi.poolManager();
    require(ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyFt] == 0
        && ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyRt] == 0,
        "SCOPE: the core owes the PoolManager nothing and is owed nothing, as every earlier call leaves it");
}

// The whole start: the state above and one caller with 1,000 USDC and no fiat tokens, who pays and is paid.
function setupMvRoundTripAfterARateRise(env e, bytes32 id, bytes data) {
    setupMetaVifiValidState(e);
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    mvTripParameters(e, id);
    mvTripBooks();
    mvTripPools();
    mvTripSurroundings(e);
    setupPoolManagerUnlocked(pm);
    mvTripNothingOpenWithV4();
    require(e.msg.sender != _MetaVifi && e.msg.sender != pm && e.msg.sender != ghostMvOneCurrencyFt
        && e.msg.sender != ghostMvOneCurrencyRt && e.msg.sender != usdc,
        "SCOPE: a caller outside the protocol");
    require(ghostERC20Balances128[usdc][e.msg.sender] == MV_TRIP_USDC_IN()
        && ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == 0,
        "SCOPE: the caller holds the 1,000 USDC it spends and no fiat tokens");
    require(data.length == 0, "UNSAFE: no callback data");
}

// v4's answer to the purchase's sale of 950.476190476190475240 redemption tokens on the pool above.
function mvTripPoolAnswersTheSale() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = mvTripPoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 633795035977594261458670733633
        && ghostPoolManagerTick[pm][pid] == 41589
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the sale, the liquidity unchanged");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][pm] == MV_TRIP_POOL_FIAT() - MV_TRIP_FIAT_FROM_SALE(),
        "TRUSTED: v4 pays the fiat tokens its curve gives for the sale");
}

// v4's answer to the exit's purchase of 1,041.356503 redemption tokens on the pool the sale leaves.
function mvTripPoolAnswersTheBuyback() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = mvTripPoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 647019203953652627146828665553
        && ghostPoolManagerTick[pm][pid] == 42002
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the purchase, the liquidity unchanged");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][pm]
        == MV_TRIP_POOL_FIAT() - MV_TRIP_FIAT_FROM_SALE() + MV_TRIP_FIAT_FOR_BUYBACK(),
        "TRUSTED: v4 charges the fiat tokens its curve asks for the purchase");
}
