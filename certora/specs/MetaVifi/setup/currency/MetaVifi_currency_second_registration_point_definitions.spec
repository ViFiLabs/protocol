// One start of a second registration: NGN near its registration and never traded, ARS about to be registered.

import "MetaVifi_currency_deployment_bounds_multi.spec";

// ==================== Definitions ====================

// What the vault's spot value takes from NGN on this start (WaterfallLib._marks): the core's vpAMM position and the
// parked tokens, in WAD.
definition MV_SECOND_REGISTRATION_NGN_POSITION() returns mathint = 4761904761904761903689;
definition MV_SECOND_REGISTRATION_NGN_PARKED() returns mathint = 35238095238095238096302;

// The vault's books after four deposits of 50,000 USDC and NGN's registration, and the core's idle USDC.
function mvSecondRegistrationFloat() {
    address usdc = _MetaVifi.usdc();
    require(ghostMvAU256 == 109500000000 && ghostMvTU256 == 500000000 && ghostMvAResU256 == 0,
        "SCOPE: 200,000 USDC paid in, 90,000 of it drawn by NGN, 500 of entry fees, nothing reserved");
    require(ERC20_ACCOUNT_BOUNDS(usdc, _MetaVifi) && ghostERC20Balances128[usdc][_MetaVifi] == 210000000000,
        "SCOPE: the core's idle USDC is the sum of its books, the Issuer's 10,000 for NGN among it");
    require(ghostERC20Decimals8[usdc] == 6, "SCOPE: the USDC has 6 decimals");
}

// The limits the two constructors take, at the deployment's config.
function mvSecondRegistrationLimits(env e) {
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
    // (config: config.toml core.rr_max, governance.windows.pause_max)
    require(_MetaVifi.rrMax(e) == 1500000000000000000 && _MetaVifi.pauseMax(e) == 604800
        // (config: config.toml governance.windows.defend_window, governance.caps.defend_cap_bps)
        && _MetaVifi.defendWindow(e) == 86400 && _MetaVifi.defendCapBps(e) == 2500,
        "SCOPE: the core's cap, its longest pause and its defend window at the deployment's config");
    // (config: config.toml termination.grace_window, governance.windows.pending_loss_window)
    require(_MetaVifi.i_graceWindow == 604800 && _MetaVifi.i_pendingLossWindow == 604800,
        "SCOPE: the core's grace and loss windows at the deployment's config");
    // (config: config.toml termination.theta_min_floor, termination.theta_min_ceiling)
    require(_MetaVifi.thetaMinFloor() == 10000000000000000 && _MetaVifi.i_thetaMinCeiling == 500000000000000000,
        "SCOPE: the range of a currency's theta floor at the deployment's config");
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
}

// No venue, no loss, no pause, and the factory's own call.
function mvSecondRegistrationCore(env e) {
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise");
    require(ghostMvAycVenuesLength == 0 && !ghostMvAycExemptionSpent && ghostMvAdapter == 0,
        "SCOPE: no venue ever listed, as the Base deployment's approved list is empty");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the two pinned venues hold nothing, neither ever listed");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0, "SCOPE: no pause ever set");
    require(MV_CURRENCY_ROW_EMPTY(to_bytes32(0)), "SCOPE: nothing written at the id zero, which no currency has");
    require(e.block.timestamp == 1794960000, "SCOPE: ARS's registration one day after NGN's");
    require(e.msg.sender == ghostMvFactory, "SCOPE: the factory calls, the only caller the code lets in");
}

// NGN's settings and its books after its registration, v4's rounding kept in the pooled and parked ones.
function mvSecondRegistrationNgn(env e) {
    bytes32 ngn = ghostMvCurrencyIdOne;
    dbCurrencyDeploymentParametersOf(ngn);
    dbCurrencyRegistrationOf(ngn, _MetaVifi.usdc(), _MetaVifi.poolManager());
    dbCurrencyClockStateOf(e, ngn);
    // (config: config/ngn.config.toml currency.theta_min, currency.vpamm.tick_spacing)
    require(ghostMvThetaMinOf256[ngn] == 100000000000000000 && ghostMvCurrencyVpammKeyTickSpacing24[ngn] == 60
        && !ghostMvCurrencyFtIsCurrency0[ngn],
        "SCOPE: NGN's theta floor and tick spacing as the config sets, its FT as currency1");
    require(!ghostMvCurrencyTerminated[ngn] && ghostMvCurrencySU256[ngn] == 100000000000
        && ghostMvCurrencyHU256[ngn] == 0 && ghostMvCurrencyXR256[ngn] == 49999999999999999978180
        && ghostMvCurrencyZF256[ngn] == 49173000000000000000000004 && ghostMvCurrencyZR256[ngn] == 21820,
        "SCOPE: NGN live, its escrow as registered, its pooled and parked books with v4's rounding, not the code's");
    require(ghostMvOtcFloorZF128[ngn] == 0 && ghostMvOtcFloorZR128[ngn] == 0 && ghostMvRentPerShare256[ngn] == 0
        && ghostMvDefendSpentOf256[ngn] == 0 && ghostMvDefendWindowStartOf256[ngn] == 0
        && ghostMvPausedUntilOf256[ngn] == 0 && ghostMvCosignedAtOf256[ngn] == 0,
        "SCOPE: NGN's desk never set, no rent, no defend spend, no pause and no co-signed close");
    require(!ghostMvThetaClockBelow[ngn] && ghostMvThetaClockBreachedAt40[ngn] == 0
        && ghostMvThetaClockSince40[ngn] == 0 && ghostMvThetaClockHeldSince40[ngn] == 0
        && ghostMvThetaClockBelowFor40[ngn] == 0 && ghostMvThetaClockPausedFor40[ngn] == 0
        && ghostMvThetaClockPauseStartedAt40[ngn] == 0,
        "SCOPE: NGN's theta clock empty, as its registration leaves it");
    // (config: config/ngn.config.toml currency.rwaFiat.decimals, zk_oracle.tau_stale)
    require(ghostERC20Decimals8[ghostMvCurrencyRwaFiat[ngn]] == 6
        && ghostOgCvlRate256[ghostMvCurrencyRateSource[ngn]][ngn] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvCurrencyRateSource[ngn]][ngn] == 1794873600
        && ghostOgCvlTauStale64[ghostMvCurrencyRateSource[ngn]][ngn] == 259200,
        "SCOPE: the Issuer's token at 6 decimals, NGN's genesis rate of 1,329 accepted a day ago");
}

// NGN's tokens near where its registration and the Issuer's seed left them, and its vpAMM at the opening premium.
// The vpAMM legs and the parked tokens keep v4's rounding, so this is not a state the code produces.
function mvSecondRegistrationNgnTokens() {
    bytes32 ngn = ghostMvCurrencyIdOne;
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvCurrencyFt[ngn];
    address rt = ghostMvCurrencyRt[ngn];
    address ssHook = ghostMvCurrencySsammKeyHooks[ngn];
    require(ERC20_ACCOUNT_BOUNDS(ft, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(ft, pm) && ERC20_ACCOUNT_BOUNDS(ft, ssHook)
        && ERC20_ACCOUNT_BOUNDS(rt, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(rt, pm),
        "SCOPE: the core, the PoolManager and the stable pool's hook are among the model's five holders");
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "SCOPE: the supplies NGN's registration mints");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[ft][pm] == 3322499999999999999999996
        && ghostERC20Balances128[ft][ssHook] == 13954500000000000000000000
        && ghostERC20Balances128[rt][_MetaVifi] == 21820
        && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the parked tokens in the core, the pooled ones in the PoolManager, the Issuer's fiat in its pool");
    bytes32 pool = ghostPoolManagerPoolId(ghostMvCurrencyVpammKeyCurrency0[ngn],
        ghostMvCurrencyVpammKeyCurrency1[ngn], require_uint24(ghostMvCurrencyVpammKeyFee24[ngn]),
        require_int24(ghostMvCurrencyVpammKeyTickSpacing24[ngn]), ghostMvCurrencyVpammKeyHooks[ngn]);
    require(ghostPoolManagerSqrtPriceX96[pm][pool] == 645843177804368339026270910302
        && ghostPoolManagerLiquidity128[pm][pool] == 407584347098855110096319,
        "SCOPE: NGN's vpAMM at its opening premium of 66.45, with the core's liquidity alone");
    vpammPinLedgerCVL(ghostMvCurrencyVpammKeyHooks[ngn], pool, 49999999999999999978180, 3322499999999999999999996);
}

// NGN's stable pool at the Issuer's genesis seed. In the code the PoolManager holds the hook's tokens and the hook
// holds claims; the model has the balance alone.
function mvSecondRegistrationNgnStablePool(env e) {
    bytes32 ngn = ghostMvCurrencyIdOne;
    address ssHook = ghostMvCurrencySsammKeyHooks[ngn];
    address rwaFiat = ghostMvCurrencyRwaFiat[ngn];
    // (config: config/ngn.config.toml currency.ssamm.amplification, currency.ssamm.commitment_lock)
    require(ghostSsCvlAmplification256[ssHook] == 1000 && ghostSsCvlCommitmentLock256[ssHook] == 604800,
        "SCOPE: the stable pool's amplification and its 7 day exit wait, as the config sets");
    require(ghostMvCurrencySsammKeyCurrency0[ngn] == ghostMvCurrencyFt[ngn]
        && ghostSsCvlReserve0128[ssHook] == 13954500000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 27909000000000000000000000,
        "SCOPE: the stable pool at the Issuer's genesis seed, the FT sorted first, both legs at par");
    require(ghostSsCvlTotalPending256[ssHook] == 0 && ghostSsCvlEscrowTotal0128[ssHook] == 0
        && ghostSsCvlEscrowTotal1128[ssHook] == 0,
        "SCOPE: no exit from the stable pool waiting and nothing held back from one");
    require(ERC20_ACCOUNT_BOUNDS(rwaFiat, ssHook) && ghostERC20Balances128[rwaFiat][ssHook] == 13954500000000,
        "SCOPE: the hook holds the Issuer's half of the seed too");
    require(_MetaVifi.genesisDOfView(e, ngn) == 27909000000000000000000000,
        "SCOPE: the depth recorded at the seed is the seed's own");
}

// ARS as the factory hands it over: its settings, its keys and the amounts GenesisMath.construct works out from them.
function mvSecondRegistrationArs(bytes32 id, DataTypes.Currency c, GenesisMath.Genesis g, uint256 thetaMin) {
    require(MV_CURRENCY_ROW_EMPTY(id), "SCOPE: nothing written for ARS yet, as its id was never registered");
    // (config: config/ars.config.toml currency.genesis.provision, currency.genesis.buffer, currency.theta_min)
    require(c.provision == 100000000000 && c.buffer == 500000000000000000 && thetaMin == 100000000000000000,
        "SCOPE: ARS's provision, the half of it held as headroom, and its theta floor at its config");
    // (config: config/ars.config.toml currency.84532.premium, zk_oracle.genesis_rate, currency.fee)
    require(c.premium == 60000000000000000000 && c.genesisOr == 1540000000000000000000
        && c.gamma == 2000000000000000 && c.alphaBps == 10000,
        "SCOPE: ARS's opening premium of 60, its genesis rate of 1,540 and its 20 bps fee at its config");
    require(g.xR == 50000000000000000000000 && g.f0 == 77000000000000000000000000
        && g.yF == 3000000000000000000000000 && g.wF == 16000000000000000000000000
        && g.zF == 58000000000000000000000000 && g.cU == 50000000000000000000000,
        "SCOPE: the genesis amounts the factory works out from that config");
    require(c.sU == 0 && c.hU == 0 && c.qU == 0 && c.bU == 0 && c.sLossU == 0 && c.bLossU == 0
        && c.xR == 0 && c.zR == 0 && c.zF == 0 && c.lockedD == 0 && !c.terminated,
        "SCOPE: every book of the entry zero, as the factory leaves them for the core to write");
    require(c.vpammKey.tickSpacing == 60 && c.ssammKey.tickSpacing == 1 && c.varqKey.tickSpacing == 1
        && !c.ftIsCurrency0 && c.rt < c.ft && c.ssammKey.currency0 < c.ssammKey.currency1
        && c.varqKey.currency0 < c.varqKey.currency1 && c.issuer != 0,
        "SCOPE: ARS's three pool keys as the factory writes them, its FT as currency1, and an Issuer named");
    require(ghostERC20TotalSupply256[c.ft] == 0 && ghostERC20TotalSupply256[c.rt] == 0
        && ghostERC20Balances128[c.ft][_MetaVifi] == 0 && ghostERC20Balances128[c.rt][_MetaVifi] == 0
        && ERC20_ACCOUNT_BOUNDS(c.ft, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(c.rt, _MetaVifi),
        "SCOPE: ARS's two tokens deployed in this very call, none of them minted yet");
    require(ghostERC20Decimals8[c.rwaFiat] == 18 && ghostOgCvlRate256[c.rateSource][id] == 1540000000000000000000,
        "SCOPE: ARS's own Issuer token at 18 decimals, and its genesis rate at the oracle");
}

// ARS's vpAMM pool as the factory opens it in the same call, before it hands ARS over: at the opening premium, empty.
function mvSecondRegistrationArsPool(DataTypes.Currency c) {
    address pm = _MetaVifi.poolManager();
    bytes32 pool = ghostPoolManagerPoolId(c.vpammKey.currency0, c.vpammKey.currency1, c.vpammKey.fee,
        c.vpammKey.tickSpacing, c.vpammKey.hooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pool] == 613698707936721051257405563935
        && ghostPoolManagerTick[pm][pool] == 40945,
        "SCOPE: ARS's vpAMM at its opening premium of 60");
    require(ghostPoolManagerLiquidity128[pm][pool] == 0
        && ghostPoolManagerPositionLiquidity128[pm][pool][position] == 0,
        "SCOPE: nobody has added liquidity to ARS's vpAMM yet");
    vpammPinLedgerCVL(c.vpammKey.hooks, pool, 0, 0);
}

// An address a deployed contract or a user can have: no precompile and none of the core's libraries.
function mvSecondRegistrationIsPlain(address a) returns bool {
    return to_mathint(a) > 65535 && !DB_CORE_LIBRARY(a);
}

// A plain address that is neither the core, the USDC, the PoolManager or a venue, nor one of NGN's own contracts.
function mvSecondRegistrationIsNew(address a) returns bool {
    bytes32 ngn = ghostMvCurrencyIdOne;
    return mvSecondRegistrationIsPlain(a) && a != _MetaVifi && a != _MetaVifi.usdc() && a != _MetaVifi.poolManager()
        && a != ghostMvVenueOne && a != ghostMvVenueTwo
        && a != ghostMvCurrencyFt[ngn] && a != ghostMvCurrencyRt[ngn] && a != ghostMvCurrencyRwaFiat[ngn]
        && a != ghostMvCurrencyRateSource[ngn] && a != ghostMvCurrencyVpammKeyHooks[ngn]
        && a != ghostMvCurrencySsammKeyHooks[ngn] && a != ghostMvCurrencyVarqKeyHooks[ngn];
}

// The core, its neighbours and NGN's contracts, each a contract of its own.
function mvSecondRegistrationNgnApart() {
    bytes32 ngn = ghostMvCurrencyIdOne;
    address usdc = _MetaVifi.usdc();
    address pm = _MetaVifi.poolManager();
    address rwaFiat = ghostMvCurrencyRwaFiat[ngn];
    address vpHook = ghostMvCurrencyVpammKeyHooks[ngn];
    address ssHook = ghostMvCurrencySsammKeyHooks[ngn];
    address varqHook = ghostMvCurrencyVarqKeyHooks[ngn];
    require(mvSecondRegistrationIsPlain(_MetaVifi) && mvSecondRegistrationIsPlain(usdc)
        && mvSecondRegistrationIsPlain(pm) && mvSecondRegistrationIsPlain(rwaFiat)
        && mvSecondRegistrationIsPlain(ghostMvCurrencyFt[ngn]) && mvSecondRegistrationIsPlain(ghostMvCurrencyRt[ngn])
        && mvSecondRegistrationIsPlain(ghostMvCurrencyRateSource[ngn]) && mvSecondRegistrationIsPlain(vpHook)
        && mvSecondRegistrationIsPlain(ssHook) && mvSecondRegistrationIsPlain(varqHook),
        "SCOPE: neither the core nor a contract around it is one of its libraries or a precompile");
    require(rwaFiat != usdc && rwaFiat != pm && rwaFiat != vpHook && rwaFiat != ssHook && rwaFiat != varqHook
        && rwaFiat != ghostMvCurrencyRateSource[ngn] && usdc != pm,
        "SCOPE: the Issuer's token is not the USDC, the PoolManager, a hook or the rate source");
    require(usdc != vpHook && usdc != ssHook && usdc != varqHook && varqHook != pm
        && vpHook != _MetaVifi && ssHook != _MetaVifi && varqHook != _MetaVifi,
        "SCOPE: no hook is the USDC or the core, and the third hook is not the PoolManager");
}

// ARS's contracts apart from NGN's: the two share the vpAMM hook and the rate source, and nothing else.
function mvSecondRegistrationArsApart(DataTypes.Currency c) {
    bytes32 ngn = ghostMvCurrencyIdOne;
    address ssHook = c.ssammKey.hooks;
    address varqHook = c.varqKey.hooks;
    require(c.vpammKey.hooks == ghostMvCurrencyVpammKeyHooks[ngn] && c.rateSource == ghostMvCurrencyRateSource[ngn],
        "SCOPE: one vpAMM hook and one rate source serve every currency of the factory");
    require(mvSecondRegistrationIsNew(c.ft) && mvSecondRegistrationIsNew(c.rt) && mvSecondRegistrationIsNew(c.rwaFiat)
        && mvSecondRegistrationIsNew(ssHook) && mvSecondRegistrationIsNew(varqHook),
        "SCOPE: ARS's three tokens and its two hooks are its own contracts, none of NGN's or the core's");
    require(c.ft != c.rwaFiat && c.rt != c.rwaFiat && ssHook != varqHook && ssHook != c.ft && ssHook != c.rt
        && ssHook != c.rwaFiat && varqHook != c.ft && varqHook != c.rt && varqHook != c.rwaFiat,
        "SCOPE: ARS's three tokens and its two hooks are five contracts");
    require(DB_HOOK_FLAGS(ssHook) == DB_SSAMM_HOOK_FLAGS() && DB_HOOK_FLAGS(varqHook) == DB_VARQ_HOOK_FLAGS(),
        "SCOPE: ARS's two hooks at the flags the factory demands");
    // (config: config/ars.config.toml currency.ssamm.amplification, currency.ssamm.commitment_lock)
    require(ghostSsCvlAmplification256[ssHook] == 1000 && ghostSsCvlCommitmentLock256[ssHook] == 604800,
        "SCOPE: ARS's stable pool at its config's amplification and 7 day exit wait");
}

// One of the core's roles: an address of its own, none of the two currencies' contracts.
function mvSecondRegistrationIsARole(address a, DataTypes.Currency c) returns bool {
    return mvSecondRegistrationIsNew(a) && a != c.ft && a != c.rt && a != c.rwaFiat && a != c.ssammKey.hooks
        && a != c.varqKey.hooks;
}

// The core's keeper, factory, vault and governance, and the Issuer the new currency names.
function mvSecondRegistrationRoles(DataTypes.Currency c) {
    address keeper = ghostMvKeeper;
    address factory = ghostMvFactory;
    address vault = ghostMvVault;
    address governance = _MetaVifi.i_governance;
    require(mvSecondRegistrationIsARole(keeper, c) && mvSecondRegistrationIsARole(factory, c)
        && mvSecondRegistrationIsARole(vault, c) && mvSecondRegistrationIsARole(governance, c)
        && keeper != factory && keeper != vault && keeper != governance && factory != vault
        && factory != governance && vault != governance,
        "SCOPE: the keeper, the factory, the vault and the governance are four contracts of their own");
    require(ghostSsCvlKeeper[ghostMvCurrencySsammKeyHooks[ghostMvCurrencyIdOne]] == keeper
        && ghostSsCvlKeeper[c.ssammKey.hooks] == keeper,
        "SCOPE: both stable pools' hooks take the core's own keeper");
    require(mvSecondRegistrationIsARole(c.issuer, c) && c.issuer != keeper && c.issuer != factory
        && c.issuer != vault && c.issuer != governance
        && mvSecondRegistrationIsARole(ghostMvCurrencyIssuer[ghostMvCurrencyIdOne], c)
        && ghostMvCurrencyIssuer[ghostMvCurrencyIdOne] != keeper
        && ghostMvCurrencyIssuer[ghostMvCurrencyIdOne] != factory
        && ghostMvCurrencyIssuer[ghostMvCurrencyIdOne] != vault
        && ghostMvCurrencyIssuer[ghostMvCurrencyIdOne] != governance,
        "SCOPE: the Issuers are addresses of their own, none of the core's roles");
}

// Everything the registration reads, over the scene's own set-up of one registered currency and a free second id.
// Each currency is at its own config, and the amounts are the code's own arithmetic on those configs.
function setupMvSecondRegistration(env e, bytes32 id, DataTypes.Currency c, GenesisMath.Genesis g, uint256 thetaMin) {
    setupMetaVifiCurrencyGenesisUnzeroed(e);
    setupMetaVifiRegistrationNeighbours(id, c, g);
    mvSecondRegistrationFloat();
    mvSecondRegistrationLimits(e);
    mvSecondRegistrationCore(e);
    mvSecondRegistrationNgn(e);
    mvSecondRegistrationNgnTokens();
    mvSecondRegistrationNgnStablePool(e);
    mvSecondRegistrationArs(id, c, g, thetaMin);
    mvSecondRegistrationArsPool(c);
    mvSecondRegistrationNgnApart();
    mvSecondRegistrationArsApart(c);
    mvSecondRegistrationRoles(c);
}

// The books the registration writes for ARS. The new vpAMM takes both genesis legs in full: the pooled redemption
// tokens are the whole mint, none is parked, and the parked fiat is the mint less the pooled leg and the Issuer's.
function mvSecondRegistrationMintAsCharged(bytes32 id) {
    require(ghostMvCurrencyXR256[id] == 50000000000000000000000 && ghostMvCurrencyZR256[id] == 0
        && ghostMvCurrencyZF256[id] == 58000000000000000000000000,
        "SCOPE: the books the code writes from ARS's genesis amounts, the pooled legs taken in full");
}
