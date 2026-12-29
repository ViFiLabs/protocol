// One swap at the desk's fill point, every value it reads fixed: 0.718049 USDC buys parked fiat tokens from the desk
// and 0.281951 USDC mints. The figures are the code's whole-number arithmetic, worked out by hand.

methods {
    // SAFE: the exit root feeds only the desk's NAV cap, which the next entry answers
    function ExitMath.tryOptimalR(uint256, uint256, uint256, uint256) internal returns (bool, uint256) => NONDET;

    // UNSAFE: the desk's NAV cap never clips the fill; here it allows 54.486991 USDC and the fill moves it by 0.340075
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => qmFillReachClipCVL(asked);
}

function qmFillReachClipCVL(uint256 asked) returns uint256 {
    return asked;
}

// What the swap gives: the fiat tokens to the swapper, the pool's part of them, and the redemption tokens minted.
definition QM_FILL_REACH_FT_OUT() returns mathint = 1392652444609200511694;
definition QM_FILL_REACH_FT_FROM_POOL() returns mathint = 18692906209200511695;
definition QM_FILL_REACH_RT_MINTED() returns mathint = 281387000000000000;

// The PoolManager's fiat tokens before the swap, the vpAMM's leg.
definition QM_FILL_REACH_MANAGER_FT() returns mathint = 66450000000000000000000;

// The books beside the point's own: the escrow, the pooled redemption tokens, the float and the token balances.
function qmFillReachBooks() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyXR256 == 1000000000000000000000
        && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: the whole provision in escrow, every redemption token pooled");
    require(ghostMvAU256 == 9750000000 && ghostMvTU256 == 250000000 && ghostMvAResU256 == 0,
        "SCOPE: a vault float of 9,750 USDC and 250 USDC of fees, nothing reserved");
    require(ghostERC20Balances128[usdc][_MetaVifi] == 110000000000
        && ghostERC20Balances128[ft][_MetaVifi] == 1000000000000000000000
        && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: the core holds the sum of its USDC books and its parked fiat tokens, no more");
    require(ghostERC20Balances128[usdc][pm] == 1000000000 && ghostERC20Balances128[ft][pm] == QM_FILL_REACH_MANAGER_FT()
        && ghostERC20Balances128[rt][pm] == 1000000000000000000000,
        "SCOPE: the PoolManager holds the vpAMM's two legs and 1,000 USDC of other pools");
    require(ghostERC20Balances128[usdc][_VARQHook] == 0 && ghostERC20Balances128[ft][_VARQHook] == 0,
        "SCOPE: the hook holds neither token between swaps");
}

// The two pools: the vpAMM at the opening premium and a stable pool at par, its D the genesis one.
function qmFillReachPools() {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0
        && ghostMvOneCurrencyVarqKeyCurrency1 == ghostMvOneCurrencyFt
        && ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt,
        "SCOPE: the config's tick spacing, the FT second in the vpAMM and VARQ keys and first in the ssAMM key");
    bytes32 pid = qmFillReachPoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerTick[pm][pid] == 41966 && ghostPoolManagerLiquidity128[pm][pid] == 8151686941977102201872
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 8151686941977102201872,
        "SCOPE: the core's full-range position at the premium, the pool's only liquidity");
    require(ghostSsCvlReserve0128[ssHook] == 132900000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 132900000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlAmplification256[ssHook] == 1000,
        "SCOPE: the ssAMM at par with a tenth of the FT supply in each leg, the config's amplification");
    env eG;
    uint256 seedD = readDSsAMMMathCVL(132900000000000000000000, 132900000000000000000000, 1000);
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000 && _MetaVifi.genesisDOfView(eG, ghostMvCurrencyIdOne) == seedD,
        "SCOPE: the theta floor of 0.1 over the seed's D, as the deployment's config sets");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 1000000000000000000000, 66450000000000000000000);
}

// The clocks and the desk's record: nothing paused, defended or below the floor, and no street price recorded yet.
function qmFillReachClocks(env e) {
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneCosignedAtOf256 == 0 && ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no co-sign, no defend window and no defend spend yet");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    env eS;
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(eS, ghostMvCurrencyIdOne);
    require(w.sBlock == 0 && w.mark == 0 && w.blockLow == 0 && w.markTime == 0 && e.block.number == 30000000,
        "SCOPE: the desk has recorded no street price yet, so it takes this block's");
    require(!ghostQmFillPointPrintPending[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne],
        "SCOPE: no newer print waits at the gate");
}

// The v4 id of the currency's vpAMM pool.
function qmFillReachPoolId() returns bytes32 {
    return ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
}

// Every value the swap reads that the point leaves free.
function setupQmFillReach(env e) {
    qmFillReachBooks();
    qmFillReachPools();
    qmFillReachClocks(e);
}

// v4's answer to the sale of the minted redemption tokens on the pool above.
function qmFillReachPoolAnswersTheSale() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = qmFillReachPoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645661497052697171727210104992
        && ghostPoolManagerTick[pm][pid] == 41960
        && ghostPoolManagerLiquidity128[pm][pid] == 8151686941977102201872,
        "TRUSTED: v4 leaves the pool at its own price and tick after the sale, the liquidity unchanged");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][pm]
        == QM_FILL_REACH_MANAGER_FT() - QM_FILL_REACH_FT_FROM_POOL() + QM_FILL_REACH_FT_OUT(),
        "TRUSTED: v4 pays the fiat tokens its curve gives for the sale; the core then pays the swapper's in");
}
