// When commitment locks, banked rent, the PoolManager delta and excess claims may move. Own file: by topic only.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-VT-01: a commitment lock the stable pool sets always ends one commitment period after the call that set it.
rule vtSsLockIsSetOnlyToOneCommitmentPeriodFromNow(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    mathint lockBefore = ghostSsUnlockAt256[owner];
    mathint commitmentLock = _ssAMMHook.commitmentLock(e);

    f(e, args);

    mathint lockAfter = ghostSsUnlockAt256[owner];
    assert(lockAfter != lockBefore && lockAfter != 0 => lockAfter == e.block.timestamp + commitmentLock,
        "a new lock runs exactly the commitment period from the call");
}

// SS-VT-02: the stable pool sets an owner's commitment lock only when that owner asks to withdraw.
rule vtSsLockIsSetOnlyByAWithdrawalRequest(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    mathint lockBefore = ghostSsUnlockAt256[owner];

    f(e, args);

    mathint lockAfter = ghostSsUnlockAt256[owner];
    assert(lockAfter != lockBefore && lockAfter != 0
        => f.selector == sig:requestRemoveLiquidity(address, uint256).selector,
        "only a withdrawal request starts or restarts a lock");
}

// SS-VT-03: the stable pool clears an owner's commitment lock only when it pays that owner out.
rule vtSsLockIsClearedOnlyByAPayout(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    mathint lockBefore = ghostSsUnlockAt256[owner];

    f(e, args);

    mathint lockAfter = ghostSsUnlockAt256[owner];
    assert(lockBefore != 0 && lockAfter == 0
        => f.selector == sig:removeLiquidity(BaseCustomAccounting.RemoveLiquidityParams).selector
        || f.selector == sig:claimBook(address).selector,
        "a lock disappears only with the payout it guarded");
}

// SS-VT-04: the rent an owner has banked with the stable pool falls only when that rent is settled.
rule vtSsBankedRentFallsOnlyWhenSettled(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    mathint bankedBefore = ghostSsRentPendingOf256[owner];

    f(e, args);

    assert(ghostSsRentPendingOf256[owner] < bankedBefore => f.selector == sig:settleRent(address).selector,
        "banked rent is only ever paid down, never dropped");
}

// SS-VT-11: only the swap callback moves the stable pool's delta at the PoolManager.
rule vtSsPoolManagerDeltaMovesOnlyInTheSwapCallback(env e, method f, calldataarg args, address currency)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address pm = _ssAMMHook.poolManager();
    mathint deltaBefore = ghostPoolManagerCurrencyDelta[pm][_ssAMMHook][currency];

    f(e, args);

    assert(ghostPoolManagerCurrencyDelta[pm][_ssAMMHook][currency] != deltaBefore
        => f.selector == sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector,
        "every entry but the swap nets its PoolManager legs to zero");
}

// SS-VT-12: only a sweep or a swap callback moves the pool's excess claims on its first currency.
rule vtSsOnlyASweepOrASwapMovesTheFirstCurrencyExcessClaims(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);
    requireSsPoolKeyInCurrencyOrder();

    address pm = _ssAMMHook.poolManager();
    uint256 claimId = require_uint256(to_mathint(ghostSsPoolKeyCurrencyZero));
    mathint excessBefore = ghostERC6909Balances128[pm][_ssAMMHook][claimId] - ghostSsReserveZero128;

    f(e, args);

    assert(ghostERC6909Balances128[pm][_ssAMMHook][claimId] - ghostSsReserveZero128 != excessBefore
        => f.selector == sig:sweep(address, address).selector
        || f.selector == sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector,
        "no entry but a sweep or a swap moves the first leg's excess claims");
}

// SS-VT-13: only a sweep or a swap callback moves the pool's excess claims on its second currency.
rule vtSsOnlyASweepOrASwapMovesTheSecondCurrencyExcessClaims(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);
    requireSsPoolKeyInCurrencyOrder();

    address pm = _ssAMMHook.poolManager();
    uint256 claimId = require_uint256(to_mathint(ghostSsPoolKeyCurrencyOne));
    mathint excessBefore = ghostERC6909Balances128[pm][_ssAMMHook][claimId] - ghostSsReserveOne128;

    f(e, args);

    assert(ghostERC6909Balances128[pm][_ssAMMHook][claimId] - ghostSsReserveOne128 != excessBefore
        => f.selector == sig:sweep(address, address).selector
        || f.selector == sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector,
        "no entry but a sweep or a swap moves the second leg's excess claims");
}
