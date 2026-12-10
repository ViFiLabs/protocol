// The PoolManager and the core can swap through, open, fund, pay out of and sweep the stable pool. Own file: by topic only.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_reachability_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-RC-01: the PoolManager can carry a fixed-input swap through the stable pool that moves both reserves.
rule rcSsThePoolManagerCanCarryAnExactInputSwap(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);
    requireSsSwapOnTheBoundPool(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    setupssAMMHookInSwap();

    mathint inBefore = params.zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outBefore = params.zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint inAfter = params.zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outAfter = params.zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    satisfy(params.amountSpecified < 0 && inAfter > inBefore && outAfter < outBefore,
        "a trade sized by its input moves both reserves");
}

// SS-RC-02: the PoolManager can carry a fixed-output swap through the stable pool that moves both reserves.
rule rcSsThePoolManagerCanCarryAnExactOutputSwap(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);
    requireSsSwapOnTheBoundPool(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    setupssAMMHookInSwap();

    mathint inBefore = params.zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outBefore = params.zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint inAfter = params.zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outAfter = params.zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    satisfy(params.amountSpecified > 0 && inAfter > inBefore && outAfter < outBefore,
        "a trade sized by its output moves both reserves");
}

// SS-RC-03: the protocol can open an empty stable pool, its first deposit minting more than the locked minimum.
rule rcSsTheCoreCanOpenThePoolWithAFirstDeposit(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();

    _ssAMMHook.addLiquidity(e, params);

    satisfy(supplyBefore == 0 && ghostSsTotalShares256 > MINIMUM_LIQUIDITY_SS_CVL(),
        "a first Guarantor can open the pool");
}

// SS-RC-04: the protocol can add a deposit to a funded stable pool that mints new shares.
rule rcSsTheCoreCanAddToAFundedPool(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint activeBefore = ghostSsTotalShares256;

    _ssAMMHook.addLiquidity(e, params);

    satisfy(supplyBefore != 0 && ghostSsTotalShares256 > activeBefore, "a later Guarantor can join the pool");
}

// SS-RC-06: the protocol can pay out an owner's pending shares once their lock has run, lowering both reserves.
rule rcSsTheCoreCanPayOutAnOwnersPendingShares(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    mathint reserveZeroBefore = ghostSsReserveZero128;
    mathint reserveOneBefore = ghostSsReserveOne128;

    _ssAMMHook.removeLiquidity(e, params);

    satisfy(params.userInputSalt == to_bytes32(owner) && ghostSsPendingShares256[owner] == 0
        && ghostSsReserveZero128 < reserveZeroBefore && ghostSsReserveOne128 < reserveOneBefore,
        "a Guarantor whose lock ran out can be paid both currencies");
}

// SS-RC-08: the protocol can sweep a stable pool holding only its locked minimum back to an empty pool.
rule rcSsTheCoreCanSweepAnAbandonedPoolBackToEmpty(env e, address to0, address to1) {
    setupssAMMHookValidState(e);

    mathint activeBefore = ghostSsTotalShares256;

    _ssAMMHook.sweep(e, to0, to1);

    satisfy(activeBefore == MINIMUM_LIQUIDITY_SS_CVL() && ghostSsTotalShares256 == 0,
        "an abandoned pool can be emptied for its next opening");
}

