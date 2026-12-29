// A vault whose one venue lost half its deposit, not marked yet, and a holder of NGN's fiat tokens about to exit.

import "MetaVifi_round_trip_rate_rise_point_definitions.spec";
import "../core/MetaVifi_real_registration_definitions.spec";

// The USDC the exit pays out, 998 USDC in 6 decimals: 1,000 USDC redeemed less the 0.2% fee.
definition MV_REFUSED_USDC_OUT() returns mathint = 998000000;

// The USDC set aside for redeemers whose epoch was fulfilled, 199,500 USDC.
definition MV_REFUSED_RESERVED() returns mathint = 199500000000;

// The USDC the vault reports behind that reservation after the venue's loss, 106,000 USDC.
definition MV_REFUSED_BACKING() returns mathint = 106000000000;

// The fiat tokens the PoolManager holds in the vpAMM before the exit; the stable pool's count at its hook instead.
definition MV_REFUSED_MANAGER_FIAT() returns mathint = 3251118443455491234456264;

// The fiat tokens the holder got for 1,100 USDC at the genesis rate.
definition MV_REFUSED_HOLDER_FIAT() returns mathint = 1530357756544508765543732;

// The fiat tokens v4 takes for the 1,000 redemption tokens the exit buys.
definition MV_REFUSED_FIAT_TO_POOL() returns mathint = 64895433401376731801732;

// All the fiat tokens the exit asks for: the pool's part and 1,329,000 for the 1,000 USDC redeemed.
definition MV_REFUSED_FIAT_IN() returns mathint = 1393895433401376731801732;

// NGN on the client's settings, one day after its registration, its rate still the genesis one.
function mvRefusedParameters(env e, bytes32 id) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated && id == ghostMvCurrencyIdOne,
        "UNSAFE: one currency registered, and live");
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0
        && ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0,
        "SCOPE: the OTC desk never set, so no fill");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000,
        "SCOPE: the provision of 100,000 USDC and the half of it held as headroom, as the config sets");
    // (config: config/ngn.config.toml currency.8453.premium, zk_oracle.genesis_rate)
    require(ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the vpAMM's opening premium of 66.45 and the genesis rate of 1,329, as the config sets");
    // (config: config/ngn.config.toml zk_oracle.genesis_rate, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][id] == 1794873600
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][id] == 259200 && e.block.timestamp == 1794960000,
        "SCOPE: the genesis rate, live from the registration one day before the exit");
}

// The currency's books after its registration and one purchase of 1,100 USDC at the genesis rate.
function mvRefusedCurrencyBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 67908976200000000000000000
        && ghostERC20TotalSupply256[rt] == 51097800000000000000000,
        "SCOPE: the supplies the genesis set and the purchase mint, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 101097800000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 2200000 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow and the fee of 2.2 USDC the purchase leaves, the hub moved into escrow before it");
    require(ghostMvOneCurrencyXR256 == 51097799999999999978180
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: the pooled redemption tokens and the parked books, which the purchase leaves as registered");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820,
        "SCOPE: the core holds the parked fiat and the parked redemption tokens, no more");
    require(ghostERC20Balances128[rt][pm] == 51097799999999999978180
        && ghostERC20Balances128[ft][pm] == MV_REFUSED_MANAGER_FIAT(),
        "SCOPE: the PoolManager holds the core's two vpAMM legs; the stable pool's fiat counts at its hook");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
}

// The vault's books: 400,000 USDC deposited, half of it redeemed and reserved, 90,000 USDC drawn by the registration.
function mvRefusedVaultBooks() {
    require(ghostMvAU256 == 308500000000 && ghostMvTU256 == 1500000000 && ghostMvAResU256 == MV_REFUSED_RESERVED(),
        "SCOPE: the vault float, the manager's fees and the reservation those three steps leave");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 6100000000,
        "SCOPE: the core's idle USDC, all its books less the 405,000 USDC deposited in the venue");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The first venue on the client's settings, listed an hour after the registration with 405,000 USDC deposited.
function mvRefusedVenue() {
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == ghostMvVenueOne
        && ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueOne] && ghostMvAycExemptionSpent,
        "UNSAFE: one venue listed, the first, so its cap skips the ramp");
    // (config: config.toml ayc.exposure_cap, ayc.max_gain_bps, ayc.max_age, ayc.freeze_window)
    require(ghostMvAycParamsExposureCap256[ghostMvVenueOne] == 500000000000
        && ghostMvAycParamsMaxGainBps256[ghostMvVenueOne] == 2000
        && ghostMvAycParamsMaxAge256[ghostMvVenueOne] == 2592000
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueOne] == 604800,
        "SCOPE: the venue's listing values as the deployment's config sets them");
    require(ghostMvAycSilentSince256[ghostMvVenueOne] == 0
        && ghostMvAycCapRaisedAt256[ghostMvVenueOne] == 1794877200
        && ghostMvAycMarked256[ghostMvVenueOne] == 405000000000,
        "SCOPE: the venue's watermark still at its deposit, since nobody has marked the loss");
    require(!ghostMvAycListed[ghostMvVenueTwo] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycParamsExposureCap256[ghostMvVenueTwo] == 0 && ghostMvAycParamsMaxGainBps256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxAge256[ghostMvVenueTwo] == 0 && ghostMvAycParamsFreezeWindow256[ghostMvVenueTwo] == 0
        && ghostMvAycSilentSince256[ghostMvVenueTwo] == 0 && ghostMvAycCapRaisedAt256[ghostMvVenueTwo] == 0
        && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the scene's second venue never listed");
}

// The listed venue as a contract of its own. AycLib.listAdapter asks a venue for usdc() and isSynchronous(), which the
// vpAMM hook does not have, so the core cannot list the hook. mvRealRoles and mvRealHolder keep the roles and the
// caller off the venue.
function mvRefusedVenueApart() {
    address venue = ghostMvVenueOne;
    require(mvRealIsAPlainAddress(venue) && venue != ghostMvOneCurrencyVpammKeyHooks
        && venue != ghostMvOneCurrencySsammKeyHooks && venue != ghostMvOneCurrencyVarqKeyHooks
        && venue != _MetaVifi && venue != _MetaVifi.usdc() && venue != _MetaVifi.poolManager()
        && venue != ghostMvOneCurrencyFt && venue != ghostMvOneCurrencyRt && venue != ghostMvOneCurrencyRwaFiat
        && venue != ghostMvOneCurrencyRateSource,
        "SCOPE: the listed venue is none of the scene's hooks, tokens and other contracts");
}

// The vpAMM pool where the purchase leaves it, and the stable pool at the Issuer's seed, which nobody has traded.
function mvRefusedPools() {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    bytes32 pid = mvTripPoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 631967695090951409871230669035
        && ghostPoolManagerTick[pm][pid] == 41532
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319,
        "SCOPE: the vpAMM where the purchase's sale leaves it, the core's full-range position its only liquidity");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    mvRealStablePoolSettings();
    mvRealStablePoolClaims();
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == 13954500000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 27909000000000000000000000,
        "SCOPE: the ssAMM at the Issuer's genesis seed, the FT sorted first, both legs at par");
    env eG;
    mvRealRecordedDepth(eG);
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000, "SCOPE: the theta floor of 0.1, as the config sets");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 51097799999999999978180, MV_REFUSED_MANAGER_FIAT());
}

// The currency's keys and hooks as the factory writes them, and its clocks as the registration leaves them.
function mvRefusedClocks(env e) {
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
}

// The addresses and limits the exit never reads, pinned so that its example can happen.
function mvRefusedDeployment(env e) {
    mvRealNoRent();
    mvRealContractsApart();
    mvRealRoles();
    mvRealHolder(e.msg.sender);
    mvRealDeploymentLimits(e);
}

// The whole start, and the holder who bought with 1,100 USDC and takes the exit's USDC itself.
function setupMvRefusedRedeemers(env e, bytes32 id, address recipient, bytes data) {
    SETUP_MV(e, e);
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    mvRefusedParameters(e, id);
    mvRefusedCurrencyBooks();
    mvRefusedVaultBooks();
    mvRefusedVenue();
    mvRefusedPools();
    mvRefusedClocks(e);
    setupPoolManagerUnlocked(pm);
    mvTripNothingOpenWithV4();
    mvRefusedDeployment(e);
    require(e.msg.sender != _MetaVifi && e.msg.sender != pm && e.msg.sender != ghostMvOneCurrencyFt
        && e.msg.sender != ghostMvOneCurrencyRt && e.msg.sender != usdc && recipient == e.msg.sender,
        "SCOPE: a caller outside the protocol, paid at its own address");
    require(ghostERC20Balances128[usdc][e.msg.sender] == 0
        && ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == MV_REFUSED_HOLDER_FIAT(),
        "SCOPE: the caller holds the fiat tokens its purchase gave and no USDC");
    require(data.length == 0, "UNSAFE: no callback data");
}

// v4's answer to the purchase of 1,000 redemption tokens, and a payer that hands over what it is asked.
function mvRefusedExitAnswers(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    bytes32 pid = mvTripPoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 644582374679495246324468654613
        && ghostPoolManagerTick[pm][pid] == 41927
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the purchase, the liquidity unchanged");
    require(ghostERC20Balances128[ft][pm] == MV_REFUSED_MANAGER_FIAT() + MV_REFUSED_FIAT_TO_POOL(),
        "TRUSTED: v4 charges the fiat tokens its curve asks for the purchase");
    require(ghostVARQCallbackLastPaid256 == ghostVARQCallbackLastOwed256
        && ghostERC20Balances128[ft][e.msg.sender] == MV_REFUSED_HOLDER_FIAT() - MV_REFUSED_FIAT_IN(),
        "SCOPE: the caller pays the fiat tokens it is asked for and sends nothing more");
}
