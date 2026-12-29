// Who may move the stable pool's reserves, shares, locks and rent, and get through its pool callbacks. Own file: by topic only.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-AC-01: only the PoolManager moves the stable pool's reserves without moving its share supply.
rule acSsOnlyThePoolManagerTradesTheReserves(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address poolManager = _ssAMMHook.poolManager();
    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint reserveZeroBefore = ghostSsReserveZero128;
    mathint reserveOneBefore = ghostSsReserveOne128;

    f(e, args);

    bool reservesMoved = ghostSsReserveZero128 != reserveZeroBefore || ghostSsReserveOne128 != reserveOneBefore;
    assert(SS_SHARE_SUPPLY() == supplyBefore && reservesMoved => e.msg.sender == poolManager,
        "a trade against the pool comes only from the PoolManager");
}

// SS-AC-02: only the protocol moves the stable pool's share supply.
rule acSsOnlyTheCoreMovesTheShareSupply(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address core = ghostSsCore;
    mathint supplyBefore = SS_SHARE_SUPPLY();

    f(e, args);

    assert(SS_SHARE_SUPPLY() != supplyBefore => e.msg.sender == core,
        "shares are minted or retired only on the core's word");
}

// SS-AC-03: only the protocol moves an owner's active shares in the stable pool.
rule acSsOnlyTheCoreMovesAnOwnersActiveShares(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address core = ghostSsCore;
    mathint sharesBefore = ghostSsShares256[owner];

    f(e, args);

    assert(ghostSsShares256[owner] != sharesBefore => e.msg.sender == core,
        "no one but the core moves a Guarantor's active shares");
}

// SS-AC-06: only the protocol moves an owner's pending shares in the stable pool.
rule acSsOnlyTheCoreMovesAnOwnersPendingShares(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address core = ghostSsCore;
    mathint pendingBefore = ghostSsPendingShares256[owner];

    f(e, args);

    assert(ghostSsPendingShares256[owner] != pendingBefore => e.msg.sender == core,
        "no one but the core moves a Guarantor's pending shares");
}

// SS-AC-07: only the protocol moves an owner's commitment lock in the stable pool.
rule acSsOnlyTheCoreMovesAnOwnersCommitmentLock(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address core = ghostSsCore;
    mathint lockBefore = ghostSsUnlockAt256[owner];

    f(e, args);

    assert(ghostSsUnlockAt256[owner] != lockBefore => e.msg.sender == core,
        "no one but the core starts or clears a Guarantor's lock");
}

// SS-AC-08: only the protocol moves an owner's rent debt in the stable pool.
rule acSsOnlyTheCoreMovesAnOwnersRentDebt(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address core = ghostSsCore;
    mathint debtBefore = ghostSsRentDebtOf256[owner];

    f(e, args);

    assert(ghostSsRentDebtOf256[owner] != debtBefore => e.msg.sender == core,
        "no one but the core re bases a Guarantor's rent debt");
}

// SS-AC-09: only the protocol moves the rent an owner has banked with the stable pool.
rule acSsOnlyTheCoreMovesAnOwnersBankedRent(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address core = ghostSsCore;
    mathint bankedBefore = ghostSsRentPendingOf256[owner];

    f(e, args);

    assert(ghostSsRentPendingOf256[owner] != bankedBefore => e.msg.sender == core,
        "no one but the core banks or pays a Guarantor's rent");
}

// SS-AC-10: no caller but the PoolManager gets through any pool callback of the stable pool's hook.
rule acSsOnlyThePoolManagerGetsThroughAPoolCallback(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    bool poolCallback = f.selector != sig:addLiquidity(BaseCustomAccounting.AddLiquidityParams).selector
        && f.selector != sig:removeLiquidity(BaseCustomAccounting.RemoveLiquidityParams).selector
        && f.selector != sig:requestRemoveLiquidity(address, uint256).selector
        && f.selector != sig:claimBook(address).selector
        && f.selector != sig:sweep(address, address).selector
        && f.selector != sig:settleRent(address).selector
        && f.selector != sig:bindCurrency(address, bytes32).selector
        && f.selector != sig:claimEscrow(address).selector;
    bool callerNotPoolManager = e.msg.sender != _ssAMMHook.poolManager();

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(poolCallback && callerNotPoolManager => reverted,
        "a caller other than the PoolManager cannot run a pool callback");
}
