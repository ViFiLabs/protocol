// Invariants of the core's books with two currencies registered. Own file: the run files of each setup bring these rules in.

import "../setup/currency/MetaVifi_currency_multi_pair.spec";
import "../setup/currency/MetaVifi_currency_pair_definitions.spec";

// MV-VS-81: with two currencies registered, the float's reserved part never exceeds the core's float.
// UNSAFE: a registration is not checked with two currencies registered
invariant reservationWithinFloatAcrossCurrencies(env e)
    ghostMvAResU256 <= ghostMvAU256
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) && !HUB_MOVE_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-82: the core's USDC and marks cover its float, manager fees and both currencies' USDC books.
// UNSAFE: registration is not checked; headroom, depth and mark moves write no book
// UNSAFE: the keeper sends the fiat before addLiquidity
// UNSAFE: writeDown is not checked; its one-currency rule is custodyGapAfterAWriteDownIsTheOtherVenuesUnbookedGain
// UNSAFE: a raise's or termination's mark moves no watermark here; the gap a cleared empty venue leaves is not seen
// UNSAFE: a raise cuts no hub or watermark here; that its real cuts to the two match is not proved
// UNSAFE: the contraction is neither proved nor violated; we lose a break inside it
invariant custodySlackNonNegativeAcrossCurrencies(env e)
    ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
        + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
        >= ghostMvAU256 + ghostMvTU256 + MV_REGISTRY_USDC_BOOKS()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) && !HUB_MOVE_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-83: each live registered currency's escrow covers its RT supply, one dollar per RT.
// UNSAFE: hub, headroom and depth moves write no book here; we lose a break in them and in registration
invariant liveHeadroomNonNegativeForEachCurrency(env e)
    forall bytes32 id. ghostMvCurrencyFt[id] != 0 && !ghostMvCurrencyTerminated[id]
        => ghostMvCurrencySU256[id] >= ghostERC20TotalSupply256[ghostMvCurrencyRt[id]] / USDC_TO_WAD_MV_CVL()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-84: each registered currency's RT sits in its vpAMM position or in the core's parked book.
// UNSAFE: hub, headroom and depth moves write no book here; we lose a break in them and in registration
invariant redemptionSupplyIsPositionPlusParkedForEachCurrency(env e)
    forall bytes32 id. ghostMvCurrencyFt[id] != 0
        => ghostERC20TotalSupply256[ghostMvCurrencyRt[id]] == ghostMvCurrencyXR256[id] + ghostMvCurrencyZR256[id]
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-85: the core holds at least the FT its parked book records for each registered currency.
// UNSAFE: hub, headroom and depth moves and registration are not checked; addLiquidity starts with both tokens paid in
invariant parkedFiatHeldForEachCurrency(env e)
    forall bytes32 id. ghostMvCurrencyFt[id] != 0
        => ghostERC20Balances128[ghostMvCurrencyFt[id]][_MetaVifi] >= ghostMvCurrencyZF256[id]
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
    preserved addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        with (env eFunc) {
        SETUP_MV(e, eFunc);
        bytes32 one = ghostMvCurrencyIdOne;
        bytes32 two = ghostMvCurrencyIdTwo;
        require(ghostERC20Balances128[ghostMvCurrencyFt[one]][_MetaVifi] >= ghostMvCurrencyZF256[one]
                + (ghostMvCurrencyFt[one] == ghostMvCurrencyFt[id] ? to_mathint(ftAmount) : 0)
                + (ghostMvCurrencyFt[one] == ghostMvCurrencyRwaFiat[id] ? to_mathint(fiatAmount) : 0)
            && ghostERC20Balances128[ghostMvCurrencyFt[two]][_MetaVifi] >= ghostMvCurrencyZF256[two]
                + (ghostMvCurrencyFt[two] == ghostMvCurrencyFt[id] ? to_mathint(ftAmount) : 0)
                + (ghostMvCurrencyFt[two] == ghostMvCurrencyRwaFiat[id] ? to_mathint(fiatAmount) : 0),
            "UNSAFE: the keeper moves both legs into the core before addLiquidity (VifiKeeper.addLiquidity)");
    }
}

// MV-VS-86: no account but the core and the PoolManager holds any registered currency's RT.
// UNSAFE: hub, headroom and depth moves write no book here; we lose a break in them and in registration
invariant redemptionHeldOnlyByCoreAndPoolForEachCurrency(env e)
    // PROVER: a manual unrolling over the pinned ids and bounded holders: no getter may sit under a forall.
    MV_ROW_HELD_ONLY_BY(ghostMvCurrencyIdOne, _MetaVifi, _MetaVifi.poolManager())
        && MV_ROW_HELD_ONLY_BY(ghostMvCurrencyIdTwo, _MetaVifi, _MetaVifi.poolManager())
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant redemptionSupplyIsPositionPlusParkedForEachCurrency(e);
    }
}

// MV-VS-87: the PoolManager holds exactly the RT of each registered currency's vpAMM position.
// UNSAFE: hub, headroom and depth moves write no book here; we lose a break in them and in registration
invariant poolRedemptionIsPositionForEachCurrency(env e)
    // PROVER: a manual unrolling over the two pinned ids: the PoolManager getter cannot sit under a forall.
    MV_ROW_POOL_HOLDS_POSITION(ghostMvCurrencyIdOne, _MetaVifi.poolManager())
        && MV_ROW_POOL_HOLDS_POSITION(ghostMvCurrencyIdTwo, _MetaVifi.poolManager())
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant redemptionSupplyIsPositionPlusParkedForEachCurrency(e);
        requireInvariant redemptionHeldOnlyByCoreAndPoolForEachCurrency(e);
    }
}

// MV-VS-88: each terminated currency carries a nonzero locked claim rate.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant terminatedHasLockedRateForEachCurrency(env e)
    forall bytes32 id. ghostMvCurrencyTerminated[id] => ghostMvCurrencyLockedD256[id] != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-89: only a terminated currency carries a locked claim rate.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant lockedRateImpliesTerminatedForEachCurrency(env e)
    forall bytes32 id. ghostMvCurrencyLockedD256[id] != 0 => ghostMvCurrencyTerminated[id]
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-90: a terminated currency keeps no RT in the parked book.
// UNSAFE: hub, headroom and depth moves write no book here; we lose a break in them and in registration
invariant terminatedHasNoParkedRedemptionForEachCurrency(env e)
    forall bytes32 id. ghostMvCurrencyTerminated[id] => ghostMvCurrencyZR256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-91: a terminated currency keeps no USDC in its hub.
// UNSAFE: hub, headroom and depth moves write no book here; we lose a break in them and in registration
invariant terminatedHasNoHubForEachCurrency(env e)
    forall bytes32 id. ghostMvCurrencyTerminated[id] => ghostMvCurrencyHU256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}

// MV-VS-92: each terminated currency owes the vault no fees.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
invariant terminatedHasNoVaultFeesForEachCurrency(env e)
    forall bytes32 id. ghostMvCurrencyTerminated[id] => ghostMvCurrencyQU256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}
