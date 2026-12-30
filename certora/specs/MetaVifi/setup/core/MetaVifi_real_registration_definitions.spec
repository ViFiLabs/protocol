// The fields a real registration sets, one function per group. Own file: a rule calls the groups its start left free.

import "MetaVifi_deployment_bounds.spec";

// --- the stable pool ---

// The stable pool's own settings and its exits, which hold from the registration on.
function mvRealStablePoolSettings() {
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    // (config: config/ngn.config.toml currency.ssamm.amplification, currency.ssamm.commitment_lock)
    require(ghostSsCvlAmplification256[ssHook] == 1000 && ghostSsCvlCommitmentLock256[ssHook] == 604800,
        "SCOPE: the stable pool's amplification and its 7 day exit wait, as the config sets");
    require(ghostSsCvlTotalPending256[ssHook] == 0 && ghostSsCvlEscrowTotal0128[ssHook] == 0
        && ghostSsCvlEscrowTotal1128[ssHook] == 0,
        "SCOPE: no exit from the stable pool waiting and nothing held back from one");
    // (config: config/ngn.config.toml currency.rwaFiat.decimals)
    require(ghostERC20Decimals8[ghostMvOneCurrencyRwaFiat] == 6,
        "SCOPE: the Issuer's own token has 6 decimals, as the config sets");
}

// The hook's tokens. In the code the PoolManager holds them and the hook holds claims; the model has the balance alone.
function mvRealStablePoolClaims() {
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    require(ghostERC20Balances128[ghostMvOneCurrencySsammKeyCurrency0][ssHook] == ghostSsCvlReserve0128[ssHook]
        && ghostERC20Balances128[ghostMvOneCurrencySsammKeyCurrency1][ssHook] == ghostSsCvlReserve1128[ssHook],
        "SCOPE: the hook's balance stands for its claims in the PoolManager, which are the pool's two reserves");
}

// The token model has five holders a token, their balances adding up to its supply. A pinned holder must be among them:
// one left out holds its tokens on top of the supply, which no ERC20 allows.
function mvRealFiatHolders() {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    address ft = ghostMvOneCurrencyFt;
    require(ERC20_ACCOUNT_BOUNDS(ft, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(ft, pm) && ERC20_ACCOUNT_BOUNDS(ft, ssHook),
        "SCOPE: the core, the PoolManager and the stable pool's hook are three of the fiat token's five holders");
    require(ERC20_ACCOUNT_BOUNDS(ghostMvOneCurrencyRwaFiat, ssHook),
        "SCOPE: the stable pool's hook is one of the five holders of the Issuer's own token");
}

// The Issuer's seed, for a start before anyone has traded in the stable pool.
function mvRealStablePoolSeed() {
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == 13954500000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 27909000000000000000000000,
        "SCOPE: the stable pool at the Issuer's genesis seed, the FT sorted first, both legs at par");
}

// The depth recorded at the seed, which nothing rewrites later.
function mvRealRecordedDepth(env e) {
    require(readDSsAMMMathCVL(13954500000000000000000000, 13954500000000000000000000, 1000)
        == 27909000000000000000000000,
        "SAFE: the depth of two equal legs is their sum at any amplification, by the pool's own formula");
    require(_MetaVifi.genesisDOfView(e, ghostMvCurrencyIdOne) == 27909000000000000000000000,
        "SCOPE: the depth recorded at the seed is the seed's own");
}

// --- the pool keys, the price and the rate ---

// The three pool keys and hooks as the factory writes them.
function mvRealPoolKeys() {
    dbOneCurrencyRegistration(_MetaVifi.usdc(), _MetaVifi.poolManager());
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
}

// The currency's vpAMM pool id, from the key the factory wrote.
function mvRealVpammPid() returns bytes32 {
    return ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
}

// The vpAMM's ledger at two legs, currency0 the redemption token and currency1 the fiat token, with no stored price.
function mvRealVpammLedger(mathint redemption, mathint fiat) {
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, mvRealVpammPid(), redemption, fiat);
}

// The vpAMM's price, tick and liquidity as the PoolManager's slot0 holds them.
function mvRealVpammAt(mathint sqrtPriceX96, mathint tick, mathint liquidity) {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == sqrtPriceX96 && ghostPoolManagerTick[pm][pid] == tick
        && ghostPoolManagerLiquidity128[pm][pid] == liquidity
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == liquidity,
        "SCOPE: the vpAMM at one price, the core's full-range position its only liquidity");
}

// The vpAMM near genesis, at the config's premium of 66.45, with v4's rounding kept. Not a state the code produces:
// a registration pools 50,000e18 redemption tokens and 3,322,500e18 fiat tokens and parks no redemption token.
function mvRealVpammAtGenesis() {
    mvRealVpammAt(645843177804368339026270910302, 41966, 407584347098855110096319);
    mvRealVpammLedger(49999999999999999978180, 3322499999999999999999996);
}

// Two raw redemption units with the genesis pair stored as their price. Not a state a close leaves: terminate
// withdraws the whole reserve, so the ledger ends at (0, 0) with the pair from before stored. The units, the fiat
// dust and the stored pair are v4's residue, kept with the books and supplies pinned beside them.
function mvRealVpammDrainedAtGenesisPrice(mathint fiat) {
    vpammPinDrainedLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, mvRealVpammPid(), 2, fiat,
        49999999999999999978180, 3322499999999999999999996);
}

// The core's open balances with v4, which every finished call settles.
function mvRealNothingOpenWithV4() {
    address pm = _MetaVifi.poolManager();
    require(ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyFt] == 0
        && ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyRt] == 0,
        "SCOPE: the core owes the PoolManager nothing and is owed nothing, as every earlier call leaves it");
}

// The rate source at one rate in WAD, accepted since the registration and still fresh.
function mvRealRateAt(env e, mathint rate) {
    address rateSource = ghostMvOneCurrencyRateSource;
    bytes32 id = ghostMvCurrencyIdOne;
    // (config: config/ngn.config.toml zk_oracle.tau_stale)
    require(ghostOgCvlRate256[rateSource][id] == rate && ghostOgCvlTauStale64[rateSource][id] == 259200,
        "SCOPE: one rate, and the window of three days the config sets");
    require(ghostOgCvlAcceptedAt64[rateSource][id] >= 1794873600
        && ghostOgCvlAcceptedAt64[rateSource][id] <= to_mathint(e.block.timestamp)
        && to_mathint(e.block.timestamp) <= ghostOgCvlAcceptedAt64[rateSource][id] + 259200,
        "SCOPE: the rate accepted since the registration and still inside its window");
}

// The rate source at the config's genesis rate of 1,329.
function mvRealGenesisRate(env e) {
    mvRealRateAt(e, 1329000000000000000000);
}

// --- the books ---

// The currency's settings, and no trade of the OTC desk.
function mvRealCurrencySettings() {
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer, currency.theta_min)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneThetaMinOf256 == 100000000000000000,
        "SCOPE: the provision, the half of it held as headroom, and the theta floor at the deployment's config");
    // (config: config/ngn.config.toml currency.8453.premium, zk_oracle.genesis_rate)
    require(ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the vpAMM's opening premium of 66.45 and the genesis rate of 1,329, as the config sets");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0
        && ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0,
        "SCOPE: the OTC desk never set, so no fill");
}

// The books and tokens near genesis, for a start before anyone has traded. The pooled and parked figures keep v4's
// rounding and are not what the code writes: xR 50,000e18, zR 0, zF 49,173,000e18.
function mvRealGenesisBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "UNSAFE: the supplies the genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0
        && ghostMvOneCurrencyXR256 == 49999999999999999978180
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: the escrow a registration leaves; the pooled and parked books with v4's rounding kept");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820
        && ghostERC20Balances128[ft][pm] == 3322499999999999999999996
        && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the core holds the parked tokens, the PoolManager the two legs of the vpAMM");
}

// No rent for a Guarantor, whose share of the fee is zero while the vault takes all of it.
function mvRealNoRent() {
    require(ghostMvOneRentPerShare256 == 0,
        "SCOPE: no rent accrued per Guarantor share, since the vault takes the whole fee");
}

// The breach record and the pauses, for a start where theta never fell below its floor.
function mvRealClocksNeverStarted(env e) {
    dbOneCurrencyClockState(e);
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no defend window or spend yet");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
}

// --- the addresses ---

// An address a deployed contract or a user can have: no precompile and none of the core's libraries.
function mvRealIsAPlainAddress(address a) returns bool {
    return to_mathint(a) > 65535 && !DB_CORE_LIBRARY(a);
}

// The tokens, the PoolManager, the hooks and the rate source, each a contract of its own.
function mvRealContractsApart() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    address rateSource = ghostMvOneCurrencyRateSource;
    address vpHook = ghostMvOneCurrencyVpammKeyHooks;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    address varqHook = ghostMvOneCurrencyVarqKeyHooks;
    require(mvRealIsAPlainAddress(usdc) && mvRealIsAPlainAddress(pm) && mvRealIsAPlainAddress(rwaFiat)
        && mvRealIsAPlainAddress(ghostMvOneCurrencyFt) && mvRealIsAPlainAddress(ghostMvOneCurrencyRt)
        && mvRealIsAPlainAddress(rateSource) && mvRealIsAPlainAddress(vpHook) && mvRealIsAPlainAddress(ssHook)
        && mvRealIsAPlainAddress(varqHook),
        "SCOPE: no token, hook or neighbour of the core is one of its libraries or a precompile");
    require(rwaFiat != usdc && rwaFiat != pm && rwaFiat != vpHook && rwaFiat != ssHook && rwaFiat != varqHook
        && rwaFiat != rateSource,
        "SCOPE: the Issuer's own token is not the USDC, the PoolManager, a hook or the rate source");
    require(usdc != vpHook && usdc != ssHook && usdc != varqHook, "SCOPE: the USDC is not a hook");
    require(varqHook != pm && varqHook != _MetaVifi && vpHook != _MetaVifi && ssHook != _MetaVifi,
        "SCOPE: no hook is the core, and the third hook is not the PoolManager");
}

// An address that is none of the scene's tokens, hooks and contracts.
function mvRealIsItsOwnAddress(address a) returns bool {
    return mvRealIsAPlainAddress(a) && a != _MetaVifi && a != _MetaVifi.usdc() && a != _MetaVifi.poolManager()
        && a != ghostMvOneCurrencyFt && a != ghostMvOneCurrencyRt && a != ghostMvOneCurrencyRwaFiat
        && a != ghostMvOneCurrencyVpammKeyHooks && a != ghostMvOneCurrencySsammKeyHooks
        && a != ghostMvOneCurrencyVarqKeyHooks && a != ghostMvOneCurrencyRateSource
        && a != ghostMvVenueOne && a != ghostMvVenueTwo;
}

// The core's keeper, factory and vault. It leaves the caller alone: a rule's caller can be one of the three.
function mvRealRoles() {
    address keeper = ghostMvKeeper;
    address factory = ghostMvFactory;
    address vault = ghostMvVault;
    require(mvRealIsItsOwnAddress(keeper) && mvRealIsItsOwnAddress(factory) && mvRealIsItsOwnAddress(vault)
        && keeper != factory && keeper != vault && factory != vault,
        "SCOPE: the keeper, the factory and the vault are three addresses of their own");
    require(ghostSsCvlKeeper[ghostMvOneCurrencySsammKeyHooks] == keeper,
        "SCOPE: the stable pool's hook takes the core's own keeper");
}

// A holder who calls or is paid, apart from the three roles too.
function mvRealHolder(address holder) {
    require(mvRealIsItsOwnAddress(holder) && holder != ghostMvKeeper && holder != ghostMvFactory
        && holder != ghostMvVault, "SCOPE: the holder is an address of its own, none of the core's three roles");
}

// --- the deployment's limits ---

// The limits the constructors take, which no rule here moves.
function mvRealDeploymentLimits(env e) {
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
    // (config: config.toml termination.theta_min_floor, core.rr_max, governance.windows.pause_max)
    require(_MetaVifi.thetaMinFloor() == 10000000000000000 && _MetaVifi.rrMax() == 1500000000000000000
        && _MetaVifi.pauseMax() == 604800,
        "SCOPE: the core's constructor values at the deployment's config");
    // (config: config.toml governance.windows.defend_window, governance.caps.defend_cap_bps)
    require(_MetaVifi.defendWindow(e) == 86400 && _MetaVifi.defendCapBps(e) == 2500,
        "SCOPE: the defend window and cap at the deployment's config");
}
