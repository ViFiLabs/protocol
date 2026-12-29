// The point's further values with 1400 FT donated to the core, above the exact-out exit's whole FT input: read only
// as a difference and as the location check's floor (a donation is unowned surplus and moves no ledger).

function qmPinAnsweredPointStateWithFtDonatedForAnExit(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvOneCurrencyZF256 == 0 && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: nothing parked, a chosen start: a registration parks 49,173,000 FT");
    require(ghostERC20Balances128[ft][_MetaVifi] == 1400000000000000000000 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: 1400 donated FT in the core, no RT, nothing parked");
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

// The four conjuncts qmContractionAnswersAtThePointButTheTake leaves out, at v4's values after the exact-out exit:
// the PoolManager's legs after the take and the swap, and the core's parked books with the 1400 donated FT.
function qmContractionTakeAtTheExactOutputPointWithFtDonatedForAnExit(env e, mathint ftIn, mathint ftCharged,
    mathint rtBought) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20Balances128[ft][pm] == 3322500000000000000000000 - ftIn + ftCharged
        && ghostERC20Balances128[rt][pm] == 50000000000000000000000 - rtBought,
        "SCOPE: the PoolManager's legs after the hook's take and the core's swap, at v4's");
    require(ghostERC20Balances128[ft][_MetaVifi] == ghostMvOneCurrencyZF256 + 1400000000000000000000
        && ghostERC20Balances128[rt][_MetaVifi] == ghostMvOneCurrencyZR256,
        "SCOPE: the core holds its parked books and the donated FT");
}
