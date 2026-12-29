// One currency both terminations can close: a purchase, the Issuer's exit, eight days under the theta floor, a co-sign.

import "../core/MetaVifi_real_registration_definitions.spec";

// The block the Issuer's exit was paid in, eight days after the registration and so past the 7 day exit wait.
definition MV_DUE_EXIT_AT() returns mathint = 1795564800;

// The books of a registration paid from two vault deposits of 50,000 USDC, then one purchase of 1,000 USDC after the
// rate rose 5%: the figures MetaVifi_round_trip_rate_rise_steps_definitions.spec states for that purchase.
// Those figures keep v4's rounding from the registration, so this is not a state the code produces.
function mvDuePointBooks(env e) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated,
        "SCOPE: the start has one registered currency, not closed yet");
    require(ghostMvOneCurrencySU256 == 100998000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 2000000 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow after the purchase, its fee of 2 USDC booked for the vault, no hub and no rent");
    require(ghostMvOneCurrencyXR256 == 50950476190476190453420
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: pooled redemption after the purchase, and parked books with v4's registration rounding");
    require(ghostMvAU256 == 9750000000 && ghostMvTU256 == 250000000 && ghostMvAResU256 == 0,
        "SCOPE: the float and the manager's fees of the two deposits, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 111000000000,
        "SCOPE: the core's idle USDC is the escrow, the vault's fee, the float and the manager's fees");
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise");
}

// The token supplies after the purchase and who holds them. The buyer and the Issuer hold the rest of the fiat tokens.
function mvDuePointTokens() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 67842659100000000000000000
        && ghostERC20TotalSupply256[rt] == 50950476190476190475240,
        "SCOPE: the supplies after the purchase");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820
        && ghostERC20Balances128[ft][pm] == 3260519084825600957105937
        && ghostERC20Balances128[rt][pm] == 50950476190476190453420,
        "SCOPE: the core holds the parked tokens, the PoolManager the two legs of the vpAMM");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    mvRealFiatHolders();
}

// The two pools: the vpAMM where the purchase left it, the stable pool after the Issuer took out all but 2,000,000 of
// its 27,909,000 shares. Its depth is 7% of the depth at the seed, under the floor of 10%.
function mvDuePointPools(env e) {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    mvRealVpammAt(633795035977594261458670733633, 41589, 407584347098855110096319);
    mvRealVpammLedger(50950476190476190453420, 3260519084825600957105937);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    mvRealNothingOpenWithV4();
    setupPoolManagerUnlocked(pm);
    mvRealStablePoolSettings();
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == 1000000000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 1000000000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 2000000000000000000000000,
        "SCOPE: the stable pool with a million of each token left, the FT sorted first, both legs at par");
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    require(readDSsAMMMathCVL(1000000000000000000000000, 1000000000000000000000000, 1000)
        == 2000000000000000000000000,
        "SAFE: the depth of two equal legs is their sum at any amplification, by the pool's own formula");
}

// The call's clocks: eight days since the pool fell under its floor, no pause, and governance's co-sign an hour old.
function mvDuePointClocks(env e) {
    dbOneCurrencyClockState(e);
    require(to_mathint(e.block.timestamp) == MV_DUE_EXIT_AT() + 691200,
        "SCOPE: the call comes eight days after the exit, past the grace window of seven");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no defend window or spend yet");
    require(ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == MV_DUE_EXIT_AT()
        && ghostMvOneThetaClockSince40 == MV_DUE_EXIT_AT() && ghostMvOneThetaClockHeldSince40 == 0
        && ghostMvOneThetaClockBelowFor40 == 0 && ghostMvOneThetaClockPausedFor40 == 0
        && ghostMvOneThetaClockPauseStartedAt40 == MV_DUE_EXIT_AT(),
        "SCOPE: the theta clock as the exit opened it, in one stretch below the floor");
    require(ghostMvOneCosignedAtOf256 == to_mathint(e.block.timestamp) - 3600,
        "SCOPE: governance co-signed the termination an hour before the call");
}

// What the registration and the deployment set, and a rate 5% above the first one, relayed again since.
function mvDuePointDeployment(env e) {
    mvRealPoolKeys();
    mvRealCurrencySettings();
    mvRealRateAt(e, 1395450000000000000000);
    mvRealNoRent();
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    // (config: config.toml termination.grace_window, termination.theta_min_ceiling,
    // governance.windows.pending_loss_window)
    require(_MetaVifi.i_graceWindow == 604800 && _MetaVifi.i_thetaMinCeiling == 500000000000000000
        && _MetaVifi.i_pendingLossWindow == 604800,
        "SCOPE: the core's grace and loss windows and its theta ceiling at the deployment's config");
    require(mvRealIsAPlainAddress(_MetaVifi), "SCOPE: the core is no precompile and none of its own libraries");
    require(to_mathint(_DbAirlockLib) > 65535 && to_mathint(_DbAycLib) > 65535
        && to_mathint(_DbGuarantorLib) > 65535 && to_mathint(_DbMintLib) > 65535
        && to_mathint(_DbOtcLib) > 65535 && to_mathint(_DbTerminationLib) > 65535
        && to_mathint(_DbVARQLib) > 65535 && to_mathint(_DbWaterfallLib) > 65535,
        "SCOPE: no library of the core sits at a precompile's address");
    require(ghostMvAycVenuesLength == 0, "SCOPE: the start has an empty venue list, as the Base deployment does");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The whole start of the call. The keeper makes it for the Curator, or for anyone once the clock is due.
function mvTerminationDuePoint(env e) {
    mvDuePointBooks(e);
    mvDuePointTokens();
    mvDuePointPools(e);
    mvDuePointClocks(e);
    mvDuePointDeployment(e);
    require(e.msg.sender == ghostMvKeeper && e.msg.value == 0, "SCOPE: the core's keeper calls");
}
