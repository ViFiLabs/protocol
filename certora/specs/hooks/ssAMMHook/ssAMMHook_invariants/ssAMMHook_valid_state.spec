// Pool invariants: sums, reserves, claims, locks, scales, binding, amplification. Own file: the others import it.

import "../setup/ssAMMHook_base.spec";
import "../setup/ssAMMHook_definitions.spec";

// SS-VS-01: every owner's active shares, the locked minimum included, sum to the active share total.
invariant activeSharesSumToTheTotal(env e)
    ghostSsTotalShares256 == SS_SHARES_SUM()
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireInvariant lockedRowIsHeldExactlyWhileThePoolHasShares(e);
    }
}

// SS-VS-02: every owner's pending shares add up to the pool's pending share total.
invariant pendingSharesSumToTheTotal(env e)
    ghostSsTotalPending256 == SS_PENDING_SHARES_SUM()
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } { preserved with (env eFunc) { SETUP_SS(e, eFunc); } }

// SS-VS-03: the pool locks the minimum liquidity while it has active shares, and locks none otherwise.
invariant lockedRowIsHeldExactlyWhileThePoolHasShares(env e)
    ghostSsShares256[0] == (ghostSsTotalShares256 != 0 ? MINIMUM_LIQUIDITY_SS_CVL() : 0)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved requestRemoveLiquidity(address owner, uint256 sharesOut) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsOwnerIsAnAccount(owner);
        requireInvariant activeSharesSumToTheTotal(e);
    }
    preserved claimBook(address owner) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsOwnerIsAnAccount(owner);
        requireInvariant activeSharesSumToTheTotal(e);
    }
    preserved with (env eFunc) { SETUP_SS(e, eFunc); }
}

// SS-VS-04: a pool with no active shares has no pending shares either.
invariant poolWithoutSharesHasNoPendingShares(env e)
    ghostSsTotalShares256 == 0 => ghostSsTotalPending256 == 0
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved requestRemoveLiquidity(address owner, uint256 sharesOut) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsOwnerExitStart(e, owner);
    }
    preserved claimBook(address owner) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsOwnerExitStart(e, owner);
    }
    preserved with (env eFunc) { SETUP_SS(e, eFunc); }
}

// SS-VS-05: a pool with no active shares holds nothing of its first currency.
invariant poolWithoutSharesHoldsNoCurrencyZero(env e)
    ghostSsTotalShares256 == 0 => ghostSsReserveZero128 == 0
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved requestRemoveLiquidity(address owner, uint256 sharesOut) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsOwnerExitStart(e, owner);
    }
    preserved claimBook(address owner) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsOwnerExitStart(e, owner);
    }
    preserved with (env eFunc) { SETUP_SS(e, eFunc); }
}

// SS-VS-06: a pool with no active shares holds nothing of its second currency.
invariant poolWithoutSharesHoldsNoCurrencyOne(env e)
    ghostSsTotalShares256 == 0 => ghostSsReserveOne128 == 0
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved requestRemoveLiquidity(address owner, uint256 sharesOut) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsOwnerExitStart(e, owner);
    }
    preserved claimBook(address owner) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsOwnerExitStart(e, owner);
    }
    preserved with (env eFunc) { SETUP_SS(e, eFunc); }
}

// SS-VS-07: the pool's PoolManager claims on its first currency cover that currency's reserve and escrow.
invariant currencyZeroReserveIsBackedByTheHooksClaims(env e)
    SS_CLAIMS_ON(_ssAMMHook.poolManager(), ghostSsPoolKeyCurrencyZero)
        >= ghostSsReserveZero128 + ghostSsEscrowTotalZero128
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved beforeSwap(address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
        with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsSwapOnTheBoundPool(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
        requireSsPoolKeyInCurrencyOrder();
    }
    preserved with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsPoolKeyInCurrencyOrder();
    }
}

// SS-VS-08: the pool's PoolManager claims on its second currency cover that currency's reserve and escrow.
invariant currencyOneReserveIsBackedByTheHooksClaims(env e)
    SS_CLAIMS_ON(_ssAMMHook.poolManager(), ghostSsPoolKeyCurrencyOne)
        >= ghostSsReserveOne128 + ghostSsEscrowTotalOne128
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved beforeSwap(address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
        with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsSwapOnTheBoundPool(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
        requireSsPoolKeyInCurrencyOrder();
    }
    preserved with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsPoolKeyInCurrencyOrder();
    }
}

// SS-VS-09: an owner has pending shares exactly while a commitment lock is recorded for that owner.
invariant pendingSharesCarryALock(env e)
    forall address o. ghostSsPendingShares256[o] != 0 <=> ghostSsUnlockAt256[o] != 0
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } { preserved with (env eFunc) { SETUP_SS(e, eFunc); } }

// SS-VS-10: once the pool is open, its first currency's frozen scale matches that currency's decimals.
invariant currencyZeroScaleMatchesItsDecimals(env e)
    ghostSsPoolKeyHooks != 0
        => SS_WAD_SCALE_OF(to_mathint(ghostERC20Decimals8[ghostSsPoolKeyCurrencyZero]), ghostSsWadScaleZero64)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved beforeInitialize(address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsPoolManagerOpensAPool(sender, key.currency0, key.currency1, key.hooks);
    }
    preserved with (env eFunc) { SETUP_SS(e, eFunc); }
}

// SS-VS-11: once the pool is open, its second currency's frozen scale matches that currency's decimals.
invariant currencyOneScaleMatchesItsDecimals(env e)
    ghostSsPoolKeyHooks != 0
        => SS_WAD_SCALE_OF(to_mathint(ghostERC20Decimals8[ghostSsPoolKeyCurrencyOne]), ghostSsWadScaleOne64)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved beforeInitialize(address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsPoolManagerOpensAPool(sender, key.currency0, key.currency1, key.hooks);
    }
    preserved with (env eFunc) { SETUP_SS(e, eFunc); }
}

// SS-VS-12: a hook bound to the protocol has a nonzero initializer on record.
invariant boundCoreHasARecordedInitializer(env e)
    ghostSsCore != 0 => ghostSsInitializer != 0
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    preserved beforeInitialize(address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96) with (env eFunc) {
        SETUP_SS(e, eFunc);
        requireSsPoolManagerOpensAPool(sender, key.currency0, key.currency1, key.hooks);
    }
    preserved with (env eFunc) { SETUP_SS(e, eFunc); }
}

// SS-VS-14: the hook was built with a positive amplification.
invariant hookAmplificationIsPositive()
    _ssAMMHook.amplification() > 0
filtered { f -> !EXCLUDED_FUNCTION_SS(f) }

// SS-VS-15: a pool with active shares holds some of its first currency.
invariant poolWithSharesHoldsSomeCurrencyZero(env e)
    ghostSsTotalShares256 != 0 => ghostSsReserveZero128 != 0
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } { preserved with (env eFunc) { SETUP_SS(e, eFunc); } }

// SS-VS-16: a pool with active shares holds some of its second currency.
invariant poolWithSharesHoldsSomeCurrencyOne(env e)
    ghostSsTotalShares256 != 0 => ghostSsReserveOne128 != 0
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } { preserved with (env eFunc) { SETUP_SS(e, eFunc); } }

// SS-VS-25: every owner's escrow of the first currency adds up to the pool's escrow total.
invariant currencyZeroEscrowSumsToTheTotal(env e)
    ghostSsEscrowTotalZero128 == SS_ESCROW_ZERO_SUM()
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } { preserved with (env eFunc) { SETUP_SS(e, eFunc); } }

// SS-VS-26: every owner's escrow of the second currency adds up to the pool's escrow total.
invariant currencyOneEscrowSumsToTheTotal(env e)
    ghostSsEscrowTotalOne128 == SS_ESCROW_ONE_SUM()
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } { preserved with (env eFunc) { SETUP_SS(e, eFunc); } }
