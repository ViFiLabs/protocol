// NGN a week after its last holder sold back and the keeper took all the depth: 8 units of liquidity are left.
// The units and the raw legs left are v4's residue, not figures shown to follow from the code's removal.

import "../core/MetaVifi_deployment_bounds.spec";
import "../core/MetaVifi_real_registration_definitions.spec";

methods {
    // SCOPE: the vault's fees at the config's values, which the depth functions compare with their floor
    function _.fees() external => mvLeftoverVaultFeesCVL() expect (uint16, uint16, uint16, uint16) UNRESOLVED;

    // SCOPE: no redemption epoch waits for its price
    function _.eligibleUnstruckEpoch() external => ALWAYS(false) UNRESOLVED;

    // SCOPE: the NAV at exit value with the 502 raw fiat units left outside the core worth nothing, as ExitMath rounds
    function WaterfallLib.navWad(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256 aU,
        address, bool) external returns (uint256) => mvLeftoverNavCVL(aU);
}

// The vault's entry, exit, management and performance fees, in bps.
function mvLeftoverVaultFeesCVL() returns (uint16, uint16, uint16, uint16) {
    return (25, 25, 0, 0);
}

// The float and the currency's escrow, hub and fee book, in WAD.
function mvLeftoverNavCVL(uint256 aU) returns uint256 {
    return require_uint256((aU + ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256) * 10^12);
}

// The hub dollars the keeper adds as depth, 1,000 USDC in 6 decimals.
definition MV_LEFTOVER_USDC() returns mathint = 1000000000;

// The liquidity left in the vpAMM, too little to show one redemption token.
definition MV_LEFTOVER_LIQUIDITY() returns mathint = 8;

// The liquidity the code adds for the 1,000 USDC.
definition MV_LEFTOVER_LIQUIDITY_ADDED() returns mathint = 10160152788724716546739;

// The two legs v4 charges for that liquidity, 1,000 redemption tokens and 103,228.70 fiat tokens.
definition MV_LEFTOVER_REDEMPTION_POOLED() returns mathint = 1000000000000000000000;
definition MV_LEFTOVER_FIAT_POOLED() returns mathint = 103228704690230634572696;

// The v4 id of the currency's vpAMM pool, and the key of the core's position in it.
function mvLeftoverPoolId() returns bytes32 {
    return ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
}

function mvLeftoverPosition() returns bytes32 {
    return ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
}

// NGN on the client's settings, two weeks after its registration, its rate the genesis one.
function mvLeftoverParameters(env e, bytes32 id) {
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
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][id] == 1796079600
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][id] == 259200 && e.block.timestamp == 1796083200,
        "SCOPE: a rate still at the genesis rate, accepted an hour before the addition");
}

// The books and tokens left when every fiat token but 500 raw units has been sold back and the depth removed.
function mvLeftoverBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 2658 && ghostERC20TotalSupply256[rt] == 2,
        "SCOPE: the supplies the last exit and the removal leave, a supply ratio still of 1329");
    require(ghostMvOneCurrencySU256 == 50000000001 && ghostMvOneCurrencyHU256 == 40115966321
        && ghostMvOneCurrencyQU256 == 19768068 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the headroom left in escrow, the hub the removal fills and the exit's fee of 19.77 USDC");
    require(ghostMvOneCurrencyXR256 == 2 && ghostMvOneCurrencyZF256 == 2075 && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: two raw redemption units booked in the pool, and the parked fiat dust");
    require(ghostERC20Balances128[ft][_MetaVifi] == 2075 && ghostERC20Balances128[rt][_MetaVifi] == 0
        && ghostERC20Balances128[ft][pm] == 83 && ghostERC20Balances128[rt][pm] == 2,
        "SCOPE: the core holds the parked dust, the PoolManager the vpAMM's; the stable pool's 500 count at its hook");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostMvAU256 == 9750000000 && ghostMvTU256 == 250000000 && ghostMvAResU256 == 0,
        "UNSAFE: the vault float two deposits of 50,000 USDC and the registration leave, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 100135734390,
        "SCOPE: the core's idle USDC is the sum of its books");
    require(ghostMvAycVenuesLength == 0 && ghostMvAdapter == 0, "UNSAFE: no venue listed and no deprecated adapter");
}

// The vpAMM with 8 units of liquidity at the price the last exit left, and the stable pool with its locked dust.
function mvLeftoverPools() {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    bytes32 pid = mvLeftoverPoolId();
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 804970236314837859267374100392
        && ghostPoolManagerTick[pm][pid] == 46371
        && ghostPoolManagerLiquidity128[pm][pid] == MV_LEFTOVER_LIQUIDITY()
        && ghostPoolManagerPositionLiquidity128[pm][pid][mvLeftoverPosition()] == MV_LEFTOVER_LIQUIDITY(),
        "SCOPE: the core's position with 8 units left, at the price of 103.23 the last exit reached");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    mvRealStablePoolSettings();
    mvRealStablePoolClaims();
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == 500 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 1 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 1000,
        "SCOPE: the stable pool with the 1,000 shares locked for good and their dust, the FT sorted first");
    env eG;
    mvRealRecordedDepth(eG);
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000, "SCOPE: the theta floor of 0.1, as the config sets");
    vpammPinDrainedLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 2, 83,
        40115966321999999978180, 4141119240816975576678872);
}

// The keys and hooks the factory writes, and the clocks: a breach open since the seed left, one week old, not enforced.
function mvLeftoverClocks(env e) {
    dbOneCurrencyRegistration(_MetaVifi.usdc(), _MetaVifi.poolManager());
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    dbOneCurrencyClockState(e);
    require(_MetaVifi.depthNextAtView(e) == e.block.timestamp,
        "SCOPE: the seven days between two depth calls have just passed");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneCosignedAtOf256 == 0 && ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no co-sign, no defend window and no defend spend yet");
    require(ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 1795478400
        && ghostMvOneThetaClockSince40 == 1795478400 && ghostMvOneThetaClockPauseStartedAt40 == 1795478400
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0,
        "SCOPE: the breach record opened by the Issuer's withdrawal, on the day of the removal");
}

// What the earlier trades leave behind: nothing open with v4, and the street price each trade records, desk set or not.
function mvLeftoverTraces(env e, bytes32 id) {
    address pm = _MetaVifi.poolManager();
    require(ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyFt] == 0
        && ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyRt] == 0,
        "SCOPE: the core owes the PoolManager nothing and is owed nothing, as every earlier call leaves it");
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, id);
    require(w.blockLow != 0 && to_mathint(w.blockLow) < to_mathint(e.block.number) && e.block.number <= max_uint32,
        "SCOPE: the street price was last recorded in an earlier block, its number under 2^32 as on Base");
    require(to_mathint(w.markTime) >= 1794873600 && to_mathint(w.markTime) <= 1795478400,
        "SCOPE: the highest street price is from a trade between the registration and the day of the removal");
}

// The addresses and limits the addition's figures do not rest on, pinned so that its example can happen.
function mvLeftoverDeployment(env e) {
    mvRealNoRent();
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
}

// The whole start, the keeper calling with 1,000 USDC of the hub.
function setupMvLeftoverPool(env e, bytes32 id, uint256 usdcFromHub) {
    SETUP_MV(e, e);
    mvLeftoverParameters(e, id);
    mvLeftoverBooks();
    mvLeftoverPools();
    mvLeftoverClocks(e);
    setupPoolManagerUnlocked(_MetaVifi.poolManager());
    mvLeftoverTraces(e, id);
    mvLeftoverDeployment(e);
    require(nativeCodesize[ghostMvVault] > 0, "TRUSTED: the deployment binds a vault with code");
    require(e.msg.sender == ghostMvKeeper, "SCOPE: the keeper, the only caller the depth functions admit");
    require(to_mathint(usdcFromHub) == MV_LEFTOVER_USDC(), "SCOPE: 1,000 USDC of the hub");
}

// v4's charge for the liquidity the code adds; a call that adds another amount keeps the model's free charge.
function mvLeftoverPoolAnswers(uint256 rPooled, uint256 fPooled) {
    require(ghostPoolManagerLiquidity128[_MetaVifi.poolManager()][mvLeftoverPoolId()]
        == MV_LEFTOVER_LIQUIDITY() + MV_LEFTOVER_LIQUIDITY_ADDED()
        => rPooled == MV_LEFTOVER_REDEMPTION_POOLED() && fPooled == MV_LEFTOVER_FIAT_POOLED(),
        "TRUSTED: v4 charges the two legs its curve asks for that liquidity, rounded up");
}
