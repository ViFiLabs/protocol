// The point's further values with one FT donated to the core: qmPinAnsweredPointState but the core's FT, read only
// as a difference and as the location check's floor (a donation is unowned surplus and moves no ledger).

function qmPinAnsweredPointStateWithDonatedFt(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvOneCurrencyZF256 == 0 && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: nothing parked, a chosen start: a registration parks 49,173,000 FT");
    require(ghostERC20Balances128[ft][_MetaVifi] == 1000000000000000000 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: one donated FT in the core, no RT, nothing parked");
    require(ghostERC20Balances128[rt][pm] == 50000000000000000000000
        && ghostERC20Balances128[ft][pm] == 3322500000000000000000000,
        "SCOPE: the PoolManager holds the core's full-range position's two legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 100000000000,
        "SCOPE: the core's idle USDC is its currency's escrow");
    require(ghostMvAResU256 == 0 && ghostMvAU256 == 0 && ghostMvTU256 == 0,
        "SCOPE: no vault float, reservation or vault USDC book yet");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneCosignedAtOf256 == 0 && ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no co-sign, no defend window and no defend spend yet");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the venue ramp at the deployment's config");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
    require(ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the OTC floors never set");
    require(_MetaVifi.thetaMinFloor() == 10000000000000000 && _MetaVifi.rrMax(e) == 1500000000000000000
        && _MetaVifi.pauseMax(e) == 604800,
        "SCOPE: the core's constructor values at the deployment's config");
    require(_MetaVifi.defendWindow(e) == 86400 && _MetaVifi.defendCapBps(e) == 2500,
        "SCOPE: the defend window and cap at the deployment's config");
    require(ghostERC20Balances128[ft][_VARQHook] == 0 && ghostERC20Balances128[_MetaVifi.usdc()][_VARQHook] == 0,
        "SCOPE: the hook holds neither the FT nor the USDC between swaps");
}

// The point's answers after the door but the four conjuncts the hook's take moves: the PoolManager's two legs and the
// core's FT and RT (a callback drawing the wrong token or amount moves all four).
function qmContractionAnswersAtThePointButTheTake(env e, mathint usdcOut, mathint priceAfter, mathint tickAfter) {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SCOPE: the TickMath summary's prices at the full range's two ticks, v4's own");
    require(ghostPoolManagerUnlocked[pm] && ghostPoolManagerLpFee24[pm][pid] == 0,
        "SCOPE: the PoolManager's lock open, as the door requires, and the pool's fee its key's zero");
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == priceAfter && ghostPoolManagerTick[pm][pid] == tickAfter
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110093601,
        "SCOPE: the pool after the core's swap at v4's price and tick, its liquidity the full-range position's");
    require(ghostERC20Balances128[usdc][_MetaVifi] == 100000000000 - usdcOut,
        "SCOPE: the core's escrow less the exit's USDC");
    require(ghostERC20Balances128[ft][_VARQHook] == 0 && ghostERC20Balances128[usdc][_VARQHook] == 0,
        "SCOPE: the hook keeps neither the FT nor the USDC it passes on");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft
        && ghostSsCvlReserve0128[ssHook] == 13290000000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13290000000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 26580000000000000000000000,
        "SCOPE: the ssAMM at the Issuer's genesis seed, the FT sorted first: W_F and its cNGN leg at par");
    env eG;
    uint256 seedD = readDSsAMMMathCVL(13290000000000000000000000, 13290000000000000000000000,
        require_uint256(ghostSsCvlAmplification256[ssHook]));
    require(ghostMvOneThetaMinOf256 == 100000000000000000
        && _MetaVifi.genesisDOfView(eG, ghostMvCurrencyIdOne) == seedD,
        "SCOPE: the naira's theta floor of 0.1 over the seed's D");
}

// The four conjuncts qmContractionAnswersAtThePointButTheTake leaves out, at v4's values with the donated FT still in
// the core: the PoolManager's legs after the hook's take and the core's swap, and the core's parked books.
function qmContractionTakeAtThePointWithDonatedFt(env e, mathint ftIn, mathint ftCharged, mathint rtBought) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20Balances128[ft][pm] == 3322500000000000000000000 - ftIn + ftCharged
        && ghostERC20Balances128[rt][pm] == 50000000000000000000000 - rtBought,
        "SCOPE: the PoolManager's legs after the hook's take and the core's swap, at v4's");
    require(ghostERC20Balances128[ft][_MetaVifi] == ghostMvOneCurrencyZF256 + 1000000000000000000
        && ghostERC20Balances128[rt][_MetaVifi] == ghostMvOneCurrencyZR256,
        "SCOPE: the core holds its parked books and the donated FT");
}
