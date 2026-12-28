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

// SS-RC-03: the protocol's first deposit can open an empty pool, minting more than the locked minimum.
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

// SS-RC-06: the protocol can pay out an owner's pending shares after their lock, lowering both reserves.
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

// SS-RC-08: the protocol can sweep a pool holding only its locked minimum back to empty.
rule rcSsTheCoreCanSweepAnAbandonedPoolBackToEmpty(env e, address to0, address to1) {
    setupssAMMHookValidState(e);

    mathint activeBefore = ghostSsTotalShares256;

    _ssAMMHook.sweep(e, to0, to1);

    satisfy(activeBefore == MINIMUM_LIQUIDITY_SS_CVL() && ghostSsTotalShares256 == 0,
        "an abandoned pool can be emptied for its next opening");
}

// SS-RC-18: the PoolManager can carry a fixed-input swap whose solved reserve needs the final correction.
// NOTE: d and y are free monotone summaries; the three short answers are the model's, unshown for the real curve.
rule rcSsThePoolManagerCanCarryAnExactInputSwapOnTheLastCorrection(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);
    requireSsSwapOnTheBoundPool(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    setupssAMMHookInSwap();
    require(ghostSsWadScaleZero64 == 1 && ghostSsWadScaleOne64 == 1,
        "SCOPE: two 18-decimal legs, where each reserve is its own WAD value");

    mathint inBefore = params.zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outBefore = params.zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    uint256 a = _ssAMMHook.amplification();
    uint256 dBefore = ghostSsAMMMathD(require_uint256(inBefore), require_uint256(outBefore), a);
    uint256 known = require_uint256(inBefore - params.amountSpecified);
    mathint first = ghostSsAMMMathY(known, dBefore, a);
    require(ghostSsAMMMathD(known, require_uint256(first), a) < dBefore
        && ghostSsAMMMathD(known, require_uint256(first + 1), a) < dBefore
        && ghostSsAMMMathD(known, require_uint256(first + 2), a) < dBefore,
        "SCOPE: the curve's answer and the next two candidates fall short of the invariant");

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint inAfter = params.zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outAfter = params.zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    satisfy(params.amountSpecified < 0 && inAfter > inBefore && outAfter < outBefore,
        "a trade sized by its input moves both reserves");
}

