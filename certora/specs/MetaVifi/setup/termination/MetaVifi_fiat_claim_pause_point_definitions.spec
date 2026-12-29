// The one start of the paused claim's point rules: one closed currency, a pause of seven days, and one holder.

import "../currency/MetaVifi_currency_single_cut_books.spec";
import "../currency/MetaVifi_round_trip_real_registration_definitions.spec";
import "../core/MetaVifi_real_whole_start_definitions.spec";

// The fiat tokens the holder claims with, 1,000 USDC at the locked rate.
definition MV_CLAIM_PAUSE_FIAT() returns uint256 = 1395450000000000000000000;

// What the close left for the holders, 10,000 USDC and the raw unit its rounding up adds.
definition MV_CLAIM_PAUSE_ESCROW() returns mathint = 10000000001;

// The Guardian's pause of the whole protocol, a day after the close, for the longest time one call allows.
definition MV_CLAIM_PAUSE_START() returns mathint = 1794960000;
definition MV_CLAIM_PAUSE_END() returns mathint = MV_CLAIM_PAUSE_START() + 604800;

// The books: 400,000 USDC deposited at the 0.25% entry fee, one currency registered with 100,000 USDC, 90,000 of it
// from the float, and closed with nothing traded against the vault.
function mvClaimPauseBooks(bytes32 id) {
    require(ghostMvCurrencyIdsLength == 1 && id == ghostMvCurrencyIdOne && ghostMvOneCurrencyTerminated,
        "SCOPE: the one registered currency, closed");
    require(ghostMvAU256 == 398999999999 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: the float and the manager's fees the close leaves, nothing reserved");
    require(ghostMvOneCurrencySU256 == MV_CLAIM_PAUSE_ESCROW() && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow keeps the holders' claim, rounded up, and the other dollar books are empty");
    require(ghostMvOneCurrencySLossU256 == 0 && ghostMvOneCurrencyBLossU256 == 0,
        "SCOPE: no loss was ever cut from the claims or the rent");
    require(ghostMvOneCurrencyLockedD256 == 1395449999999999999999 && ghostMvOneCurrencyZF256 == 0
        && ghostMvOneCurrencyZR256 == 0, "SCOPE: the rate the close locks, and nothing parked");
    require(ghostMvOneCurrencyXR256 == 2 && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 2,
        "SCOPE: the two raw redemption tokens the close's rounded pull leaves in the pool");
    require(!ghostMvOneCurrencyFtIsCurrency0,
        "SCOPE: the fiat token is the pool's currency1, the order this locked rate comes from");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 410000000000,
        "SCOPE: the core's idle USDC is the float, the fees and the escrow");
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed");
}

// One holder outside the protocol, with no USDC and the fiat tokens of two claims, so the second claim could still be
// made if the first were paid.
function mvClaimPauseHolder(address holder) {
    address ft = ghostMvOneCurrencyFt;
    address usdc = _MetaVifi.usdc();
    require(holder != _MetaVifi && holder != _MetaVifi.poolManager() && holder != ft
        && holder != ghostMvOneCurrencyRt && holder != usdc, "SCOPE: a holder outside the protocol");
    require(ghostERC20TotalSupply256[ft] == 13954500000000000000000058,
        "SCOPE: the fiat supply the close leaves, the dust its rounded pull keeps in the pool included");
    require(ghostERC20Balances128[ft][holder] == 2 * MV_CLAIM_PAUSE_FIAT() && ghostERC20Balances128[usdc][holder] == 0,
        "SCOPE: the holder has the fiat tokens of two claims and no USDC");
}

// The rest of a real registration that a claim never reads: the pool keys, the currency's settings and the clocks, and
// the core's roles, hooks and tokens apart, the holder included.
function mvClaimPauseRealRegistration(env e) {
    mvTripPinTheContractsApart();
    mvTripPinTheRoles(e.msg.sender);
    dbOneCurrencyRegistration(_MetaVifi.usdc(), _MetaVifi.poolManager());
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    dbOneCurrencyClockState(e);
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer, currency.8453.premium)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneCurrencyPremium256 == 66450000000000000000
        // (config: config/ngn.config.toml zk_oracle.genesis_rate)
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the genesis fields as the deployment's config sets them");
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000
        // (config: config/ngn.config.toml currency.vpamm.tick_spacing, currency.theta_min)
        && ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && ghostMvOneThetaMinOf256 == 100000000000000000,
        "UNSAFE: only the client's 20 bps swap fee is checked, with the config's tick spacing and theta floor");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
}

// The two calls: the same holder, one day into the pause and at its deadline, the first block no longer paused.
function setupMvClaimPausePoint(env ePaused, env eAfter, bytes32 id) {
    setupMetaVifi(ePaused);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    setupEnv(eAfter);
    mvClaimPauseBooks(id);
    mvClaimPauseHolder(ePaused.msg.sender);
    require(ghostMvPausedUntil256 == MV_CLAIM_PAUSE_END() && ghostMvPausedUntilOfZero256 == MV_CLAIM_PAUSE_END()
        && ghostMvOnePausedUntilOf256 == 0, "SCOPE: the whole protocol paused, the currency not by itself");
    require(ePaused.block.timestamp == MV_CLAIM_PAUSE_START() + 86400, "SCOPE: the first claim, one day in");
    require(eAfter.block.timestamp == MV_CLAIM_PAUSE_END() && eAfter.block.number >= ePaused.block.number,
        "SCOPE: the second claim, at the deadline");
    require(eAfter.msg.sender == ePaused.msg.sender && eAfter.msg.value == 0, "SCOPE: the same holder claims again");
    mvClaimPauseRealRegistration(ePaused);
}

// The pools after the close. The holder's fiat tokens are the fifth of its seed the Issuer took out before it: with the
// registration nine days before the pause, the seven-day exit ends in time.
function mvClaimPausePools() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    mvRealVpammAt(645843177804368339026270910302, 41966, 7);
    mvRealVpammDrainedAtGenesisPrice(58);
    require(ghostERC20Balances128[ft][pm] == 58 && ghostERC20Balances128[rt][pm] == 2
        && ghostERC20Balances128[ft][_MetaVifi] == 0 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: the raw units the close leaves in the pool, and none of either token with the core");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft
        && ghostSsCvlReserve0128[ssHook] == 11163600000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 11163600000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 22327200000000000000000000,
        "SCOPE: the stable pool with four fifths of the Issuer's seed, the FT sorted first, both legs at par");
}

// The clocks after a close that governance co-signed, theta never below its floor.
function mvClaimPauseClocks() {
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    require(ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no defend window or spend yet");
    require(ghostMvOneCosignedAtOf256 > MV_CLAIM_PAUSE_START() - 86400 - 604800
        && ghostMvOneCosignedAtOf256 <= MV_CLAIM_PAUSE_START() - 86400,
        "SCOPE: a co-sign that had not lapsed at the close, its date still on record");
}

// What the start above still leaves free, for both rules: the pools, the rate, the clocks, every fiat holder counted
// against the supply, the deployment's limits, and the second claim in a block of its own.
function mvClaimPauseWholeRealStart(env ePaused, env eAfter) {
    mvRealPoolKeys();
    mvRealStablePoolSettings();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(ePaused);
    mvClaimPausePools();
    mvRealGenesisRate(ePaused);
    mvRealCurrencySettings();
    mvRealNoRent();
    mvClaimPauseClocks();
    mvRealNothingOpenWithV4();
    mvRealContractsApart();
    mvRealRoles();
    mvRealHolder(ePaused.msg.sender);
    mvRealDeploymentLimits(ePaused);
    mvRealWholeStart(false);
    require(eAfter.block.number > ePaused.block.number, "SCOPE: the second claim, six days later, in a later block");
}
