// The core's invariants: float, USDC, escrow and supplies. Own file: its run files add each setup; others import it.

import "../setup/currency/MetaVifi_currency_single.spec";
import "../setup/MetaVifi_definitions.spec";

// MV-VS-01: the reserved part of the float never exceeds the float the protocol holds.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant reservationWithinFloat(env e)
    ghostMvAResU256 <= ghostMvAU256
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-02: the protocol's USDC and watermarks cover its float, manager purse and the currency's USDC books.
// UNSAFE: registration is not checked, and the keeper sends the fiat before addLiquidity; we lose both cases
// UNSAFE: writeDown is not checked; a gap it opens is left to custodyGapAfterAWriteDownIsTheOtherVenuesUnbookedGain
// UNSAFE: marks and raises move no watermark; the gap from clearing an empty venue's watermark is not seen
// UNSAFE: in realizeForLoss and markYield, a raise's cuts to the hub and the watermarks are not proved to match
invariant custodySlackNonNegative(env e)
    ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
        + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
        >= ghostMvAU256 + ghostMvTU256 + MV_REGISTERED_USDC_BOOKS()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listVenuesAreListed(e);
        requireInvariant listedVenueInList(e);
        requireInvariant unlistedVenueHasNoWatermark(e);
        requireInvariant venueListUnique(e);
    }
}

// MV-VS-03: a live registered currency's fiat escrow covers its redemption token supply at the USDC scale.
// NOTE: Proved per function: baseline run, variant's capped run as printed, runs alone; declare reached at a point.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant liveHeadroomNonNegative(env e)
    ghostMvOneCurrencyFt != 0 && !ghostMvOneCurrencyTerminated
        => ghostMvOneCurrencySU256 >= ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
        requireInvariant rrMaxAtLeastPar();
    }
}

// MV-VS-04: every RT of a registered currency is in its vpAMM position or parked book.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant redemptionSupplyIsPositionPlusParked(env e)
    ghostMvOneCurrencyFt != 0
        => ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == ghostMvOneCurrencyXR256 + ghostMvOneCurrencyZR256
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-05: the core holds at least the fiat-tracking tokens a registered currency's parked book records.
// UNSAFE: registration is not checked, and the keeper sends the fiat before addLiquidity; we lose both cases
invariant parkedFiatHeld(env e)
    ghostMvOneCurrencyFt != 0 => ghostERC20Balances128[ghostMvOneCurrencyFt][_MetaVifi] >= ghostMvOneCurrencyZF256
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
    preserved addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
        require(ghostERC20Balances128[ghostMvOneCurrencyFt][_MetaVifi] >= ghostMvOneCurrencyZF256 + ftAmount,
            "UNSAFE: the keeper moves the FT leg into the core before addLiquidity (VifiKeeper.addLiquidity)");
    }
}

// MV-VS-06: no account but the protocol and the PoolManager holds a registered currency's RT.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant redemptionHeldOnlyByCoreAndPool(env e)
    // PROVER: a manual unrolling over the five bounded holders: the PoolManager getter cannot sit under a forall.
    ghostMvOneCurrencyFt != 0 => MV_HELD_ONLY_BY(ghostMvOneCurrencyRt, _MetaVifi, _MetaVifi.poolManager())
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant redemptionSupplyIsPositionPlusParked(e);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-07: the PoolManager holds exactly the redemption tokens of a registered currency's vpAMM position.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant poolRedemptionIsPosition(env e)
    ghostMvOneCurrencyFt != 0
        => ghostERC20Balances128[ghostMvOneCurrencyRt][_MetaVifi.poolManager()] == ghostMvOneCurrencyXR256
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant redemptionSupplyIsPositionPlusParked(e);
        requireInvariant redemptionHeldOnlyByCoreAndPool(e);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-08: a terminated currency carries a nonzero locked claim rate.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant terminatedHasLockedRate(env e)
    ghostMvOneCurrencyTerminated => ghostMvOneCurrencyLockedD256 != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-09: a currency carries a locked claim rate only once it is terminated.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant lockedRateImpliesTerminated(env e)
    ghostMvOneCurrencyLockedD256 != 0 => ghostMvOneCurrencyTerminated
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-10: a terminated currency keeps no redemption tokens in the parked book.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant terminatedHasNoParkedRedemption(env e)
    ghostMvOneCurrencyTerminated => ghostMvOneCurrencyZR256 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-11: a terminated currency keeps no USDC on the hub.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant terminatedHasNoHub(env e)
    ghostMvOneCurrencyTerminated => ghostMvOneCurrencyHU256 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-12: a terminated currency owes the vault no fees.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant terminatedHasNoVaultFees(env e)
    ghostMvOneCurrencyTerminated => ghostMvOneCurrencyQU256 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-13: every id in the currency registry names a registered currency.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant listedCurrencyRegistered(env e)
    ghostMvCurrencyIdsLength > 0 => ghostMvOneCurrencyFt != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_CORE_MV(e, eFunc); }
}

// MV-VS-14: a registered currency is listed in the currency registry.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant registeredCurrencyListed(env e)
    ghostMvOneCurrencyFt != 0 => ghostMvCurrencyIdsLength > 0 && ghostMvCurrencyIdsElements[0] == ghostMvCurrencyIdOne
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
    }
}

// MV-VS-16: the desk's fiat floor is at most all the fiat parked at genesis.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant otcRetentionFloorWithinOne(env e)
    ghostMvOneOtcFloorZF128 <= MAX_OTC_FLOOR_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-17: the desk's redemption token floor is at most all the tokens parked at genesis.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant otcRedemptionFloorWithinOne(env e)
    ghostMvOneOtcFloorZR128 <= MAX_OTC_FLOOR_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-18a: a registered currency has a nonzero theta floor.
// UNSAFE: swaps, registration, the mark, the write-down, the raise and termination are cut; we lose a break in them
invariant registeredCurrencyHasThetaFloorWithFloorHeld(env e)
    ghostMvOneCurrencyFt != 0 => ghostMvOneThetaMinOf256 != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        // setThetaMin, the one writer of the floor in this scene, refuses a value under the deployment's minimum.
        require(_MetaVifi.thetaMinFloor() > 0,
            "SAFE: the constructor refuses a theta floor of zero, and it is immutable");
    }
}

// MV-VS-19: the global pause deadline and the copy every currency's theta clock reads agree.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant globalPauseCopiesAgree(env e)
    ghostMvPausedUntil256 == ghostMvPausedUntilOfZero256
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-20: the global pause never runs past the longest pause the protocol admits, counted from now.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant globalPauseWithinLongestPause(env e)
    ghostMvPausedUntil256 <= e.block.timestamp + _MetaVifi.pauseMax()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-21: a currency's pause never runs past the longest pause the protocol admits, counted from now.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant currencyPauseWithinLongestPause(env e)
    ghostMvOnePausedUntilOf256 <= e.block.timestamp + _MetaVifi.pauseMax()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-22: the global pause deadline is either unset or a real time.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant globalPauseAboveEnvFloor(env e)
    ghostMvPausedUntil256 != 0 => ghostMvPausedUntil256 >= MIN_BLOCK_TIMESTAMP()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-23: a currency's pause deadline is either unset or a real time.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant currencyPauseAboveEnvFloor(env e)
    ghostMvOnePausedUntilOf256 != 0 => ghostMvOnePausedUntilOf256 >= MIN_BLOCK_TIMESTAMP()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-24: a currency's termination cosign is never stamped in the future.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant cosignNotAfterNow(env e)
    ghostMvOneCosignedAtOf256 <= e.block.timestamp
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-25: a currency's termination cosign stamp is either unset or a real time.
// NOTE: Proved per function: the base case and some functions on the whole rule's job, the rest one function per job.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant cosignAboveEnvFloor(env e)
    ghostMvOneCosignedAtOf256 != 0 => ghostMvOneCosignedAtOf256 >= MIN_BLOCK_TIMESTAMP()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-26: a currency's defend window never starts in the future.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant defendWindowStartNotAfterNow(env e)
    ghostMvOneDefendWindowStartOf256 <= e.block.timestamp
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-27: a currency's defend window start is either unset or a real time.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant defendWindowStartAboveEnvFloor(env e)
    ghostMvOneDefendWindowStartOf256 != 0 => ghostMvOneDefendWindowStartOf256 >= MIN_BLOCK_TIMESTAMP()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-28: a currency whose theta clock reads below its floor has an open breach record.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant belowFloorImpliesOpenBreach(env e)
    ghostMvOneThetaClockBelow => ghostMvOneThetaClockBreachedAt40 != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-29: a theta clock with no open breach record has no stretch started.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant noBreachRecordHasNoStretchStart(env e)
    ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockSince40 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-30: a theta clock with no open breach record holds no interrupted recovery.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant noBreachRecordHasNoHeldStart(env e)
    ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockHeldSince40 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-31: a theta clock with no open breach record has no breach time saved.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant noBreachRecordHasNoTimeBelow(env e)
    ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockBelowFor40 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-32: a theta clock with no open breach record has counted no paused time.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant noBreachRecordHasNoPausedTime(env e)
    ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockPausedFor40 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
        requireInvariant belowFloorImpliesOpenBreach(e);
    }
}

// MV-VS-33: a theta clock with no open breach record has no pause count running.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant noBreachRecordHasNoPauseStart(env e)
    ghostMvOneThetaClockBreachedAt40 == 0 => ghostMvOneThetaClockPauseStartedAt40 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
        requireInvariant belowFloorImpliesOpenBreach(e);
    }
}

// MV-VS-34: a theta clock counts paused time exactly while its currency reads below the floor.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unsettledPauseStartIffBelowFloor(env e)
    ghostMvOneThetaClockPauseStartedAt40 != 0 <=> ghostMvOneThetaClockBelow
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-35: a breach record never opens after the recovery it holds interrupted.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant breachStartNotAfterHeldStart(env e)
    ghostMvOneThetaClockHeldSince40 != 0 => ghostMvOneThetaClockBreachedAt40 <= ghostMvOneThetaClockHeldSince40
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant heldStartNotAfterStretchStart(e);
        requireInvariant noBreachRecordHasNoStretchStart(e);
        requireInvariant breachTimeWithinTheRecordsAge(e);
    }
}

// MV-VS-36: an interrupted recovery never starts after the dip that interrupted it.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant heldStartNotAfterStretchStart(env e)
    ghostMvOneThetaClockHeldSince40 <= ghostMvOneThetaClockSince40
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant stretchStartNotAfterNow(e);
    }
}

// MV-VS-37: a theta clock's current stretch never starts in the future.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant stretchStartNotAfterNow(env e)
    ghostMvOneThetaClockSince40 <= e.block.timestamp
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant heldStartNotAfterStretchStart(e);
    }
}

// MV-VS-38: a dip's pause count never starts before the dip itself.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant pauseStartNotBeforeStretchStart(env e)
    ghostMvOneThetaClockBelow => ghostMvOneThetaClockSince40 <= ghostMvOneThetaClockPauseStartedAt40
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant stretchStartNotAfterNow(e);
    }
}

// MV-VS-39: a pause start on a currency's theta clock is never in the future.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant pauseStartNotAfterNow(env e)
    ghostMvOneThetaClockPauseStartedAt40 <= e.block.timestamp
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-40: an open breach record starts at a real time.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant breachRecordAboveEnvFloor(env e)
    ghostMvOneThetaClockBreachedAt40 != 0 => ghostMvOneThetaClockBreachedAt40 >= MIN_BLOCK_TIMESTAMP()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-41a: a dip never counts more paused time than has passed since it began.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant thetaClockPausedTimeWithinOpenStretch(env e)
    (ghostMvOneThetaClockBelow
        => ghostMvOneThetaClockPausedFor40 <= ghostMvOneThetaClockPauseStartedAt40 - ghostMvOneThetaClockSince40)
    && (!ghostMvOneThetaClockBelow => ghostMvOneThetaClockPausedFor40 == 0)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant stretchStartNotAfterNow(e);
        requireInvariant pauseStartNotBeforeStretchStart(e);
        requireInvariant pauseStartNotAfterNow(e);
        requireInvariant unsettledPauseStartIffBelowFloor(e);
        requireInvariant belowFloorImpliesOpenBreach(e);
    }
}

// MV-VS-42: every venue on the venue list is marked listed.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant listVenuesAreListed(env e)
    forall mathint i. 0 <= i && i < ghostMvAycVenuesLength => ghostMvAycListed[ghostMvAycVenuesElements[i]]
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant venueListUnique(e);
    }
}

// MV-VS-43: every listed venue is on the venue list.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant listedVenueInList(env e)
    // PROVER: the list holds at most two venues, so membership is written over its two positions.
    forall address v. ghostMvAycListed[v]
        => (ghostMvAycVenuesLength > 0 && ghostMvAycVenuesElements[0] == v)
            || (ghostMvAycVenuesLength > 1 && ghostMvAycVenuesElements[1] == v)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listVenuesAreListed(e);
        requireInvariant venueListUnique(e);
    }
}

// MV-VS-44: the venue list never holds one venue twice.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant venueListUnique(env e)
    ghostMvAycVenuesLength == 2 => ghostMvAycVenuesElements[0] != ghostMvAycVenuesElements[1]
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listVenuesAreListed(e);
        requireInvariant listedVenueInList(e);
    }
}

// MV-VS-45: only a listed venue is marked closed.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant closedVenueStaysListed(env e)
    forall address v. ghostMvAycClosed[v] => ghostMvAycListed[v]
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-46: a closed venue has no exposure cap.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant closedVenueHasNoCap(env e)
    forall address v. ghostMvAycClosed[v] => ghostMvAycParamsExposureCap256[v] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant closedVenueStaysListed(e);
    }
}

// MV-VS-47: an unlisted venue has no exposure cap.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unlistedVenueHasNoCap(env e)
    forall address v. !ghostMvAycListed[v] => ghostMvAycParamsExposureCap256[v] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-48: an unlisted venue has no gain ceiling.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unlistedVenueHasNoGainCeiling(env e)
    forall address v. !ghostMvAycListed[v] => ghostMvAycParamsMaxGainBps256[v] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-49: an unlisted venue has no maximum report age.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unlistedVenueHasNoMaxAge(env e)
    forall address v. !ghostMvAycListed[v] => ghostMvAycParamsMaxAge256[v] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-50: an unlisted venue has no freeze window.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unlistedVenueHasNoFreezeWindow(env e)
    forall address v. !ghostMvAycListed[v] => ghostMvAycParamsFreezeWindow256[v] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-51: an unlisted venue carries no silence stamp.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
// UNSAFE: it borrows one 998 USDC exit, read, not run; idle money pays; we lose venue-paid exits, removed venues
// UNSAFE: it borrows one purchase, read, not run, which prints In progress; we lose its own example
invariant unlistedVenueNotSilent(env e)
    forall address v. !ghostMvAycListed[v] => ghostMvAycSilentSince256[v] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-52: an unlisted venue carries no watermark.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unlistedVenueHasNoWatermark(env e)
    forall address v. !ghostMvAycListed[v] => ghostMvAycMarked256[v] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listVenuesAreListed(e);
        requireInvariant listedVenueInList(e);
    }
}

// MV-VS-53: a listed venue's maximum report age is at least one day.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant listedVenueMaxAgeAtLeastOneDay(env e)
    forall address v. ghostMvAycListed[v] => ghostMvAycParamsMaxAge256[v] >= AYC_MAX_AGE_MIN_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-54: a listed venue's maximum report age is at most thirty days.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant listedVenueMaxAgeAtMostThirtyDays(env e)
    forall address v. ghostMvAycListed[v] => ghostMvAycParamsMaxAge256[v] <= AYC_MAX_AGE_MAX_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-55: a listed venue's recorded gain ceiling is at most 100 % of its principal.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant listedVenueGainCeilingAtMostWhole(env e)
    forall address v. ghostMvAycListed[v] => ghostMvAycParamsMaxGainBps256[v] <= BPS_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-56: a listed venue's freeze window never exceeds the longest pause the protocol admits.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant listedVenueFreezeWithinLongestPause(env e)
    // PROVER: a manual unrolling over the two pinned venues: the pause getter cannot sit under a forall.
    MV_FREEZE_WITHIN(ghostMvVenueOne, _MetaVifi.pauseMax()) && MV_FREEZE_WITHIN(ghostMvVenueTwo, _MetaVifi.pauseMax())
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-57: a listed venue always has a time recorded for its last cap raise.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant listedVenueRaiseStampAboveEnvFloor(env e)
    forall address v. ghostMvAycListed[v] => ghostMvAycCapRaisedAt256[v] >= MIN_BLOCK_TIMESTAMP()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-58: a venue's last cap raise is never stamped in the future.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant venueRaiseStampNotAfterNow(env e)
    forall address v. ghostMvAycCapRaisedAt256[v] <= e.block.timestamp
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-59: a venue's silence stamp is never in the future.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant venueSilenceNotAfterNow(env e)
    forall address v. ghostMvAycSilentSince256[v] <= e.block.timestamp
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-60: once any venue is listed, the one time listing exemption is spent.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant listedVenueImpliesExemptionSpent(env e)
    forall address v. ghostMvAycListed[v] => ghostMvAycExemptionSpent
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-61: the exposure ramp's initial cap is positive.
// UNSAFE: registration of a currency is not checked; we lose a break inside it. MV-VS-61 to 67 also leave initialize out.
invariant rampInitialCapPositive(env e)
    ghostMvAycRampInitialBps256 > 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-62: the exposure ramp's initial cap stays within the compiled maximum of 500 bps.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant rampInitialCapWithinCompiledMaximum(env e)
    ghostMvAycRampInitialBps256 <= RAMP_INITIAL_MAX_BPS_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-63: the exposure ramp's step is positive.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant rampStepPositive(env e)
    ghostMvAycRampStepBps256 > 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-64: the exposure ramp's step stays within the compiled maximum of 500 bps.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant rampStepWithinCompiledMaximum(env e)
    ghostMvAycRampStepBps256 <= RAMP_STEP_MAX_BPS_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-65: the exposure ramp's ceiling is at least its initial cap.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant rampCeilingAtLeastInitialCap(env e)
    ghostMvAycRampCeilingBps256 >= ghostMvAycRampInitialBps256
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-66: the exposure ramp's ceiling stays within the compiled maximum of 4000 bps.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant rampCeilingWithinCompiledMaximum(env e)
    ghostMvAycRampCeilingBps256 <= RAMP_CEILING_MAX_BPS_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-67: the exposure ramp's window lasts at least one day.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant rampWindowAtLeastOneDay(env e)
    ghostMvAycRampWindow256 >= RAMP_WINDOW_MIN_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-72: an unregistered currency id carries no pause deadline.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unregisteredCurrencyNotPaused(env e)
    ghostMvOneCurrencyFt == 0 => ghostMvOnePausedUntilOf256 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-73: an unregistered currency id carries no termination cosign.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unregisteredCurrencyNotCosigned(env e)
    ghostMvOneCurrencyFt == 0 => ghostMvOneCosignedAtOf256 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-74: an unregistered currency id has spent no defend budget.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unregisteredCurrencyHasNoDefendSpend(env e)
    ghostMvOneCurrencyFt == 0 => ghostMvOneDefendSpentOf256 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-75: an unregistered currency id has no defend window started.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unregisteredCurrencyHasNoDefendWindow(env e)
    ghostMvOneCurrencyFt == 0 => ghostMvOneDefendWindowStartOf256 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-76: an unregistered currency id carries no OTC premium limit.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unregisteredCurrencyHasNoOtcLimit(env e)
    ghostMvOneCurrencyFt == 0 => ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-77: an unregistered currency id carries no OTC fiat retention floor.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unregisteredCurrencyHasNoRetentionFloor(env e)
    ghostMvOneCurrencyFt == 0 => ghostMvOneOtcFloorZF128 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-78: an unregistered currency id carries no OTC redemption retention floor.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unregisteredCurrencyHasNoRedemptionFloor(env e)
    ghostMvOneCurrencyFt == 0 => ghostMvOneOtcFloorZR128 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-79: an unregistered currency id carries no rent index.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unregisteredCurrencyHasNoRentIndex(env e)
    ghostMvOneCurrencyFt == 0 => ghostMvOneRentPerShare256 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-80: an unregistered currency id carries no theta breach record.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant unregisteredCurrencyHasNoBreachRecord(env e)
    ghostMvOneCurrencyFt == 0 => ghostMvOneThetaClockBreachedAt40 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}

// MV-VS-106: the theta floor every registration is checked against is positive.
// NOTE: Proved per function: baseline run; variant asserts on a run alone, reaches at bound 1, a path at every bound.
invariant thetaFloorIsPositive()
    _MetaVifi.thetaMinFloor() > 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) }

// MV-VS-108: the reserve ratio cap of convertExcessHeadroom is at or above par.
// NOTE: Proved per function: every assert and three reaches on the whole rule's job, two alone, one of them at bound 1.
invariant rrMaxAtLeastPar()
    _MetaVifi.rrMax() >= 10^18
filtered { f -> !EXCLUDED_FUNCTION_MV(f) }

// MV-VS-110: the longest pause the protocol admits is positive and at most seven days.
// NOTE: Proved per function: every assert and three reaches on the whole rule's job, two per function at bound 1.
invariant pauseMaxWithinOneWeek()
    _MetaVifi.pauseMax() > 0 && _MetaVifi.pauseMax() <= 604800
filtered { f -> !EXCLUDED_FUNCTION_MV(f) }

// MV-VS-111: the defend window lasts at least one day.
// NOTE: Proved per function: every assert and four reaches on the whole rule's job, the fifth reach alone at bound 1.
// UNSAFE: its examples are two borrowed swaps, read, not run; the purchase prints In progress; we lose its own
invariant defendWindowAtLeastOneDay(env e)
    _MetaVifi.defendWindow(e) >= 86400
filtered { f -> !EXCLUDED_FUNCTION_MV(f) }

// MV-VS-112: the defend cap is positive and stays within the compiled maximum of 2500 bps.
// NOTE: Proved per function: every assert and three reaches on the whole rule's job, two per function at bound 1.
// UNSAFE: its examples are two borrowed swaps, read, not run; the purchase prints In progress; we lose its own
invariant defendCapWithinCompiledMaximum(env e)
    _MetaVifi.defendCapBps(e) > 0 && _MetaVifi.defendCapBps(e) <= 2500
filtered { f -> !EXCLUDED_FUNCTION_MV(f) }

// MV-VS-113: the three retired per-currency clock records stay empty.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
// UNSAFE: it borrows one 998 USDC exit, read, not run; idle money pays; we lose venue-paid exits, removed venues
// UNSAFE: it borrows one purchase, read, not run, which prints In progress; we lose its own example
invariant retiredClockRecordsStayEmpty(env e)
    ghostMvRetiredThetaBreachedAtOf256 == 0 && ghostMvPausedForOf256 == 0 && ghostMvPauseStartedAtOf256 == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-114: a breach record never counts more time below than has passed since it opened.
// PROVER: case split on a cut recovery: while below, the bound is its start, else the stretch's own start
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant breachTimeWithinTheRecordsAge(env e)
    ghostMvOneThetaClockBreachedAt40 != 0 => ghostMvOneThetaClockBelowFor40 + ghostMvOneThetaClockBreachedAt40
        <= (ghostMvOneThetaClockBelow && ghostMvOneThetaClockHeldSince40 != 0 ? ghostMvOneThetaClockHeldSince40
            : ghostMvOneThetaClockSince40)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
        requireInvariant noBreachRecordHasNoTimeBelow(e);
        requireInvariant noBreachRecordHasNoStretchStart(e);
        requireInvariant breachStartNotAfterHeldStart(e);
        requireInvariant heldStartNotAfterStretchStart(e);
        requireInvariant stretchStartNotAfterNow(e);
    }
}
