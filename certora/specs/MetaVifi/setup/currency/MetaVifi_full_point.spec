// The single lanes' full point: the registration point with every value a core invariant reads pinned.

import "MetaVifi_single_point_expansion.spec";

// Every further value a core invariant reads, at what its writer admits or the deployment's config sets.
function mvSwapDoorPinFullPoint(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    mvPinContractionPointState(e);
    require(ghostMvOneCurrencyZF256 == 0 && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: nothing parked, as a registration whose hub moved into escrow leaves the books");
    require(ghostERC20Balances128[ft][_MetaVifi] == 0 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: the core holds neither leg, nothing being parked");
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
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed, as the Base deployment's approved list is empty");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycParamsExposureCap256[ghostMvVenueOne] == 0 && ghostMvAycParamsExposureCap256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxGainBps256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxGainBps256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxAge256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxAge256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueOne] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueTwo] == 0
        && ghostMvAycSilentSince256[ghostMvVenueOne] == 0 && ghostMvAycSilentSince256[ghostMvVenueTwo] == 0
        && ghostMvAycCapRaisedAt256[ghostMvVenueOne] == 0 && ghostMvAycCapRaisedAt256[ghostMvVenueTwo] == 0
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the two pinned venues' rows empty, neither ever listed");
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the venue ramp at the deployment's config");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
    require(ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the OTC floors never set");
    require(_MetaVifi.thetaMinFloor() == 10000000000000000 && _MetaVifi.rrMax() == 1500000000000000000
        && _MetaVifi.pauseMax() == 604800,
        "SCOPE: the core's constructor values at the deployment's config");
    require(_MetaVifi.defendWindow(e) == 86400 && _MetaVifi.defendCapBps(e) == 2500,
        "SCOPE: the defend window and cap at the deployment's config");
}

// Every core invariant, asserted: a rule that pins the full point and calls this checks the point inside them.
function mvSwapDoorPointHoldsEveryInvariant(env e) {
    assert(
        ghostMvAResU256 <= ghostMvAU256,
        "reservationWithinFloat");
    assert(
        ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
            + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
            >= ghostMvAU256 + ghostMvTU256 + MV_REGISTERED_USDC_BOOKS(),
        "custodySlackNonNegative");
    assert(
        ghostMvOneCurrencyFt != 0 && !ghostMvOneCurrencyTerminated
            => ghostMvOneCurrencySU256 >= ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL(),
        "liveHeadroomNonNegative");
    assert(
        ghostMvOneCurrencyFt != 0
            => ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == ghostMvOneCurrencyXR256 + ghostMvOneCurrencyZR256,
        "redemptionSupplyIsPositionPlusParked");
    assert(
        ghostMvOneCurrencyFt != 0 => ghostERC20Balances128[ghostMvOneCurrencyFt][_MetaVifi] >= ghostMvOneCurrencyZF256,
        "parkedFiatHeld");
    assert(
        ghostMvOneCurrencyFt != 0 => MV_HELD_ONLY_BY(ghostMvOneCurrencyRt, _MetaVifi, _MetaVifi.poolManager()),
        "redemptionHeldOnlyByCoreAndPool");
    assert(
        ghostMvOneCurrencyFt != 0
            => ghostERC20Balances128[ghostMvOneCurrencyRt][_MetaVifi.poolManager()] == ghostMvOneCurrencyXR256,
        "poolRedemptionIsPosition");
    assert(
        ghostMvOneCurrencyTerminated => ghostMvOneCurrencyLockedD256 != 0,
        "terminatedHasLockedRate");
    assert(
        ghostMvOneCurrencyLockedD256 != 0 => ghostMvOneCurrencyTerminated,
        "lockedRateImpliesTerminated");
    assert(
        ghostMvOneCurrencyTerminated => ghostMvOneCurrencyZR256 == 0,
        "terminatedHasNoParkedRedemption");
    assert(
        ghostMvOneCurrencyTerminated => ghostMvOneCurrencyHU256 == 0,
        "terminatedHasNoHub");
    assert(
        ghostMvOneCurrencyTerminated => ghostMvOneCurrencyQU256 == 0,
        "terminatedHasNoVaultFees");
    assert(
        ghostMvCurrencyIdsLength > 0 => ghostMvOneCurrencyFt != 0,
        "listedCurrencyRegistered");
    assert(
        ghostMvOneCurrencyFt != 0 => ghostMvCurrencyIdsLength > 0
            && ghostMvCurrencyIdsElements[0] == ghostMvCurrencyIdOne,
        "registeredCurrencyListed");
    assert(
        ghostMvOneOtcFloorZF128 <= MAX_OTC_FLOOR_MV_CVL(),
        "otcRetentionFloorWithinOne");
    assert(
        ghostMvOneOtcFloorZR128 <= MAX_OTC_FLOOR_MV_CVL(),
        "otcRedemptionFloorWithinOne");
    assert(
        ghostMvOneCurrencyFt != 0 => ghostMvOneThetaMinOf256 != 0,
        "registeredCurrencyHasThetaFloor");
    assert(
        ghostMvPausedUntil256 == ghostMvPausedUntilOfZero256,
        "globalPauseCopiesAgree");
    assert(
        ghostMvPausedUntil256 <= e.block.timestamp + _MetaVifi.pauseMax(),
        "globalPauseWithinLongestPause");
    assert(
        ghostMvOnePausedUntilOf256 <= e.block.timestamp + _MetaVifi.pauseMax(),
        "currencyPauseWithinLongestPause");
    assert(
        ghostMvPausedUntil256 != 0 => ghostMvPausedUntil256 >= MIN_BLOCK_TIMESTAMP(),
        "globalPauseAboveEnvFloor");
    assert(
        ghostMvOnePausedUntilOf256 != 0 => ghostMvOnePausedUntilOf256 >= MIN_BLOCK_TIMESTAMP(),
        "currencyPauseAboveEnvFloor");
    assert(
        ghostMvOneCosignedAtOf256 <= e.block.timestamp,
        "cosignNotAfterNow");
    assert(
        ghostMvOneCosignedAtOf256 != 0 => ghostMvOneCosignedAtOf256 >= MIN_BLOCK_TIMESTAMP(),
        "cosignAboveEnvFloor");
    assert(
        ghostMvOneDefendWindowStartOf256 <= e.block.timestamp,
        "defendWindowStartNotAfterNow");
    assert(
        ghostMvOneDefendWindowStartOf256 != 0 => ghostMvOneDefendWindowStartOf256 >= MIN_BLOCK_TIMESTAMP(),
        "defendWindowStartAboveEnvFloor");
    assert(
        ghostMvOneThetaClockBelow => ghostMvOneThetaClockBreachedAt40 != 0,
        "belowFloorImpliesOpenBreach");
    assert(
        ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockSince40 == 0,
        "noBreachRecordHasNoStretchStart");
    assert(
        ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockHeldSince40 == 0,
        "noBreachRecordHasNoHeldStart");
    assert(
        ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockBelowFor40 == 0,
        "noBreachRecordHasNoTimeBelow");
    assert(
        ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockPausedFor40 == 0,
        "noBreachRecordHasNoPausedTime");
    assert(
        ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockPauseStartedAt40 == 0,
        "noBreachRecordHasNoPauseStart");
    assert(
        ghostMvOneThetaClockPauseStartedAt40 != 0 <=> ghostMvOneThetaClockBelow,
        "unsettledPauseStartIffBelowFloor");
    assert(
        ghostMvOneThetaClockBreachedAt40 <= ghostMvOneThetaClockHeldSince40,
        "breachStartNotAfterHeldStart");
    assert(
        ghostMvOneThetaClockHeldSince40 <= ghostMvOneThetaClockSince40,
        "heldStartNotAfterStretchStart");
    assert(
        ghostMvOneThetaClockSince40 <= e.block.timestamp,
        "stretchStartNotAfterNow");
    assert(
        ghostMvOneThetaClockBelow => ghostMvOneThetaClockSince40 <= ghostMvOneThetaClockPauseStartedAt40,
        "pauseStartNotBeforeStretchStart");
    assert(
        ghostMvOneThetaClockPauseStartedAt40 <= e.block.timestamp,
        "pauseStartNotAfterNow");
    assert(
        ghostMvOneThetaClockBreachedAt40 != 0 => ghostMvOneThetaClockBreachedAt40 >= MIN_BLOCK_TIMESTAMP(),
        "breachRecordAboveEnvFloor");
    assert(
        ghostMvOneThetaClockPausedFor40 <= ghostMvOneThetaClockBelowFor40
            + (ghostMvOneThetaClockBelow ? ghostMvOneThetaClockPauseStartedAt40 - ghostMvOneThetaClockSince40 : 0),
        "pausedTimeWithinTimeBelow");
    assert(
        forall mathint i. 0 <= i && i < ghostMvAycVenuesLength => ghostMvAycListed[ghostMvAycVenuesElements[i]],
        "listVenuesAreListed");
    assert(
        forall address v. ghostMvAycListed[v]
            => (ghostMvAycVenuesLength > 0 && ghostMvAycVenuesElements[0] == v)
                || (ghostMvAycVenuesLength > 1 && ghostMvAycVenuesElements[1] == v),
        "listedVenueInList");
    assert(
        ghostMvAycVenuesLength == 2 => ghostMvAycVenuesElements[0] != ghostMvAycVenuesElements[1],
        "venueListUnique");
    assert(
        forall address v. ghostMvAycClosed[v] => ghostMvAycListed[v],
        "closedVenueStaysListed");
    assert(
        forall address v. ghostMvAycClosed[v] => ghostMvAycParamsExposureCap256[v] == 0,
        "closedVenueHasNoCap");
    assert(
        forall address v. !ghostMvAycListed[v] => ghostMvAycParamsExposureCap256[v] == 0,
        "unlistedVenueHasNoCap");
    assert(
        forall address v. !ghostMvAycListed[v] => ghostMvAycParamsMaxGainBps256[v] == 0,
        "unlistedVenueHasNoGainCeiling");
    assert(
        forall address v. !ghostMvAycListed[v] => ghostMvAycParamsMaxAge256[v] == 0,
        "unlistedVenueHasNoMaxAge");
    assert(
        forall address v. !ghostMvAycListed[v] => ghostMvAycParamsFreezeWindow256[v] == 0,
        "unlistedVenueHasNoFreezeWindow");
    assert(
        forall address v. !ghostMvAycListed[v] => ghostMvAycSilentSince256[v] == 0,
        "unlistedVenueNotSilent");
    assert(
        forall address v. !ghostMvAycListed[v] => ghostMvAycMarked256[v] == 0,
        "unlistedVenueHasNoWatermark");
    assert(
        forall address v. ghostMvAycListed[v] => ghostMvAycParamsMaxAge256[v] >= AYC_MAX_AGE_MIN_MV_CVL(),
        "listedVenueMaxAgeAtLeastOneDay");
    assert(
        forall address v. ghostMvAycListed[v] => ghostMvAycParamsMaxAge256[v] <= AYC_MAX_AGE_MAX_MV_CVL(),
        "listedVenueMaxAgeAtMostThirtyDays");
    assert(
        forall address v. ghostMvAycListed[v] => ghostMvAycParamsMaxGainBps256[v] <= BPS_MV_CVL(),
        "listedVenueGainCeilingAtMostWhole");
    assert(
        MV_FREEZE_WITHIN(ghostMvVenueOne, _MetaVifi.pauseMax())
            && MV_FREEZE_WITHIN(ghostMvVenueTwo, _MetaVifi.pauseMax()),
        "listedVenueFreezeWithinLongestPause");
    assert(
        forall address v. ghostMvAycListed[v] => ghostMvAycCapRaisedAt256[v] >= MIN_BLOCK_TIMESTAMP(),
        "listedVenueRaiseStampAboveEnvFloor");
    assert(
        forall address v. ghostMvAycCapRaisedAt256[v] <= e.block.timestamp,
        "venueRaiseStampNotAfterNow");
    assert(
        forall address v. ghostMvAycSilentSince256[v] <= e.block.timestamp,
        "venueSilenceNotAfterNow");
    assert(
        forall address v. ghostMvAycListed[v] => ghostMvAycExemptionSpent,
        "listedVenueImpliesExemptionSpent");
    assert(
        ghostMvAycRampInitialBps256 > 0,
        "rampInitialCapPositive");
    assert(
        ghostMvAycRampInitialBps256 <= RAMP_INITIAL_MAX_BPS_MV_CVL(),
        "rampInitialCapWithinCompiledMaximum");
    assert(
        ghostMvAycRampStepBps256 > 0,
        "rampStepPositive");
    assert(
        ghostMvAycRampStepBps256 <= RAMP_STEP_MAX_BPS_MV_CVL(),
        "rampStepWithinCompiledMaximum");
    assert(
        ghostMvAycRampCeilingBps256 >= ghostMvAycRampInitialBps256,
        "rampCeilingAtLeastInitialCap");
    assert(
        ghostMvAycRampCeilingBps256 <= RAMP_CEILING_MAX_BPS_MV_CVL(),
        "rampCeilingWithinCompiledMaximum");
    assert(
        ghostMvAycRampWindow256 >= RAMP_WINDOW_MIN_MV_CVL(),
        "rampWindowAtLeastOneDay");
    assert(
        ghostMvAdapter == 0,
        "deprecatedAdapterUnset");
    assert(
        ghostMvOneCurrencyFt == 0 => ghostMvOnePausedUntilOf256 == 0,
        "unregisteredCurrencyNotPaused");
    assert(
        ghostMvOneCurrencyFt == 0 => ghostMvOneCosignedAtOf256 == 0,
        "unregisteredCurrencyNotCosigned");
    assert(
        ghostMvOneCurrencyFt == 0 => ghostMvOneDefendSpentOf256 == 0,
        "unregisteredCurrencyHasNoDefendSpend");
    assert(
        ghostMvOneCurrencyFt == 0 => ghostMvOneDefendWindowStartOf256 == 0,
        "unregisteredCurrencyHasNoDefendWindow");
    assert(
        ghostMvOneCurrencyFt == 0 => ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "unregisteredCurrencyHasNoOtcLimit");
    assert(
        ghostMvOneCurrencyFt == 0 => ghostMvOneOtcFloorZF128 == 0,
        "unregisteredCurrencyHasNoRetentionFloor");
    assert(
        ghostMvOneCurrencyFt == 0 => ghostMvOneOtcFloorZR128 == 0,
        "unregisteredCurrencyHasNoRedemptionFloor");
    assert(
        ghostMvOneCurrencyFt == 0 => ghostMvOneRentPerShare256 == 0,
        "unregisteredCurrencyHasNoRentIndex");
    assert(
        ghostMvOneCurrencyFt == 0 => ghostMvOneThetaClockBreachedAt40 == 0,
        "unregisteredCurrencyHasNoBreachRecord");
    assert(
        _MetaVifi.thetaMinFloor() > 0,
        "thetaFloorIsPositive");
    assert(
        _MetaVifi.rrMax() >= 10^18,
        "rrMaxAtLeastPar");
    assert(
        ghostMvOneCurrencyFt != 0 && !ghostMvOneCurrencyTerminated
            => ghostERC20TotalSupply256[ghostMvOneCurrencyRt] > 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] > 0,
        "liveCurrencyHasBothSupplies");
    assert(
        _MetaVifi.pauseMax() > 0 && _MetaVifi.pauseMax() <= 604800,
        "pauseMaxWithinOneWeek");
    assert(
        _MetaVifi.defendWindow(e) >= 86400,
        "defendWindowAtLeastOneDay");
    assert(
        _MetaVifi.defendCapBps(e) > 0 && _MetaVifi.defendCapBps(e) <= 2500,
        "defendCapWithinCompiledMaximum");
    assert(
        ghostMvRetiredThetaBreachedAtOf256 == 0 && ghostMvPausedForOf256 == 0 && ghostMvPauseStartedAtOf256 == 0,
        "retiredClockRecordsStayEmpty");
    assert(
        ghostMvOneThetaClockBreachedAt40 != 0 => ghostMvOneThetaClockBelowFor40 + ghostMvOneThetaClockBreachedAt40
            <= (ghostMvOneThetaClockBelow ? ghostMvOneThetaClockHeldSince40 : ghostMvOneThetaClockSince40),
        "breachTimeWithinTheRecordsAge");
}
