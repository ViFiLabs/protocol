// Which calls move the stable pool's reserves against its share supply, and when pending and active shares move. Own file: by topic only.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-ST-01: a call that leaves the stable pool's share supply unchanged never raises both reserves at once.
rule stSsCallKeepingTheShareSupplyNeverRaisesBothReserves(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint reserveZeroBefore = ghostSsReserveZero128;
    mathint reserveOneBefore = ghostSsReserveOne128;

    f(e, args);

    assert(SS_SHARE_SUPPLY() == supplyBefore
        => !(ghostSsReserveZero128 > reserveZeroBefore && ghostSsReserveOne128 > reserveOneBefore),
        "the pool takes in both currencies only for shares it mints");
}

// SS-ST-02: a call that leaves the stable pool's share supply unchanged never lowers both reserves at once.
rule stSsCallKeepingTheShareSupplyNeverLowersBothReserves(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint reserveZeroBefore = ghostSsReserveZero128;
    mathint reserveOneBefore = ghostSsReserveOne128;

    f(e, args);

    assert(SS_SHARE_SUPPLY() == supplyBefore
        => !(ghostSsReserveZero128 < reserveZeroBefore && ghostSsReserveOne128 < reserveOneBefore),
        "the pool pays out both currencies only for shares it retires");
}

// SS-ST-03: the stable pool's share supply grows only with a deposit of the pool's first currency.
rule stSsShareSupplyGrowsOnlyWithTheFirstReserve(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint reserveBefore = ghostSsReserveZero128;

    f(e, args);

    assert(SS_SHARE_SUPPLY() > supplyBefore => ghostSsReserveZero128 > reserveBefore,
        "no share is minted without currency0 coming in");
}

// SS-ST-04: the stable pool's share supply grows only with a deposit of the pool's second currency.
rule stSsShareSupplyGrowsOnlyWithTheSecondReserve(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint reserveBefore = ghostSsReserveOne128;

    f(e, args);

    assert(SS_SHARE_SUPPLY() > supplyBefore => ghostSsReserveOne128 > reserveBefore,
        "no share is minted without currency1 coming in");
}

// SS-ST-05: a call that retires stable pool shares never raises the pool's first reserve.
rule stSsShareSupplyFallsWithoutRaisingTheFirstReserve(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint reserveBefore = ghostSsReserveZero128;

    f(e, args);

    assert(SS_SHARE_SUPPLY() < supplyBefore => ghostSsReserveZero128 <= reserveBefore,
        "retiring shares never adds currency0 to the pool");
}

// SS-ST-06: a call that retires stable pool shares never raises the pool's second reserve.
rule stSsShareSupplyFallsWithoutRaisingTheSecondReserve(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint reserveBefore = ghostSsReserveOne128;

    f(e, args);

    assert(SS_SHARE_SUPPLY() < supplyBefore => ghostSsReserveOne128 <= reserveBefore,
        "retiring shares never adds currency1 to the pool");
}

// SS-ST-07: an owner's pending shares drop before its commitment lock ends only when its book is closed.
rule stSsPendingSharesLeaveBeforeTheLockEndsOnlyThroughTheBook(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint pendingBefore = ghostSsPendingShares256[owner];
    mathint lockBefore = ghostSsUnlockAt256[owner];

    f(e, args);

    assert(ghostSsPendingShares256[owner] < pendingBefore && e.block.timestamp < lockBefore
        => f.selector == sig:claimBook(address).selector,
        "only a book closure lets locked pending shares out early");
}

// SS-ST-08: outside the locked minimum, active shares move only with a rent debt re-based at the rent index.
rule stSsActiveRowMovesOnlyWithItsRentDebtRebased(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint sharesBefore = ghostSsShares256[owner];
    mathint index = ghostMvCvlRentIndex256[ghostSsCurrencyId];

    f(e, args);

    mathint sharesAfter = ghostSsShares256[owner];
    assert(owner != 0 && sharesAfter != sharesBefore
        => ghostSsRentDebtOf256[owner] == sharesAfter * index / WAD_SS_CVL(),
        "a holder's rent debt follows every move of their active shares");
}

// SS-ST-09: a call that retires stable pool shares never lowers the pool's first reserve per remaining share.
rule stSsExitNeverLowersTheFirstReservePerShare(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint reserveBefore = ghostSsReserveZero128;

    f(e, args);

    mathint supplyAfter = SS_SHARE_SUPPLY();
    assert(supplyAfter < supplyBefore => ghostSsReserveZero128 * supplyBefore >= reserveBefore * supplyAfter,
        "an exit leaves every remaining share at least its slice of currency0");
}

// SS-ST-10: a call that retires stable pool shares never lowers the pool's second reserve per remaining share.
rule stSsExitNeverLowersTheSecondReservePerShare(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint reserveBefore = ghostSsReserveOne128;

    f(e, args);

    mathint supplyAfter = SS_SHARE_SUPPLY();
    assert(supplyAfter < supplyBefore => ghostSsReserveOne128 * supplyBefore >= reserveBefore * supplyAfter,
        "an exit leaves every remaining share at least its slice of currency1");
}
