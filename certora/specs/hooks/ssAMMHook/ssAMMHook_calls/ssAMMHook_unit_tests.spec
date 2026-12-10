// The hook's permission flags and replies, fee override, rent settlement and the payout and swap minima. Own file: by topic only.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-UT-01: the stable pool's hook asks the PoolManager to call it before every pool initialization.
rule utSsHookAsksToBeCalledBeforeEveryInitialization(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeInitialize, "the hook asks to be called before a pool opens");
}

// SS-UT-02: the stable pool's hook asks the PoolManager to call it before every liquidity addition.
rule utSsHookAsksToBeCalledBeforeEveryLiquidityAddition(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeAddLiquidity, "the hook asks to be called before a liquidity addition");
}

// SS-UT-03: the stable pool's hook asks the PoolManager to call it before every liquidity removal.
rule utSsHookAsksToBeCalledBeforeEveryLiquidityRemoval(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeRemoveLiquidity, "the hook asks to be called before a liquidity removal");
}

// SS-UT-04: the stable pool's hook asks the PoolManager to call it before every swap.
rule utSsHookAsksToBeCalledBeforeEverySwap(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeSwap, "the hook asks to be called before a swap");
}

// SS-UT-05: the stable pool's hook asks the PoolManager to apply the delta its swap callback returns.
rule utSsHookAsksThePoolManagerToBookItsSwapDelta(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeSwapReturnDelta, "the hook asks the PoolManager to honour its swap delta");
}

// SS-UT-06: no unimplemented callback is requested by the stable pool's hook.
rule utSsHookAsksForNoCallbackItLeavesUnimplemented(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(!permissions.afterInitialize && !permissions.afterAddLiquidity && !permissions.afterRemoveLiquidity
        && !permissions.afterSwap && !permissions.beforeDonate && !permissions.afterDonate,
        "the hook asks for no callback it leaves unimplemented");
}

// SS-UT-07: the stable pool's hook asks the PoolManager to honour no returned delta but its swap delta.
rule utSsHookAsksForNoOtherReturnedDelta(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(!permissions.afterSwapReturnDelta && !permissions.afterAddLiquidityReturnDelta
        && !permissions.afterRemoveLiquidityReturnDelta,
        "the hook asks the PoolManager to honour no other returned delta");
}

// SS-UT-08: a stable pool swap overrides no pool fee, the pool charging none.
rule utSsSwapOverridesNoFee(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupssAMMHookValidState(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    assert(feeOverride == 0, "a stable swap adds no fee to the pool's own");
}

// SS-UT-10: a swap the stable pool admits gets the reply the PoolManager accepts.
rule utSsAdmittedSwapGetsTheAnswerThePoolManagerAccepts(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    assert(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector),
        "an admitted swap is answered as the PoolManager expects");
}

// SS-UT-11: settling a holder's rent leaves that holder nothing claimable.
rule utSsSettleRentLeavesNothingClaimable(env e, address holder) {
    setupssAMMHookValidState(e);

    _ssAMMHook.settleRent(e, holder);

    assert(_ssAMMHook.claimableRent(e, holder) == 0, "right after a settlement no further rent is due to the holder");
}

// SS-UT-12: a payout the stable pool completes pays at least the first currency's minimum its owner named.
rule utSsPayoutPaysAtLeastTheCurrencyZeroMinimum(env e, BaseCustomAccounting.RemoveLiquidityParams params) {
    setupssAMMHookValidState(e);

    mathint reserveZeroBefore = ghostSsReserveZero128;

    _ssAMMHook.removeLiquidity(e, params);

    assert(reserveZeroBefore - ghostSsReserveZero128 >= to_mathint(params.amount0Min),
        "a completed withdrawal pays no less currency0 than its owner asked for");
}

// SS-UT-13: a payout the stable pool completes pays at least the second currency's minimum its owner named.
rule utSsPayoutPaysAtLeastTheCurrencyOneMinimum(env e, BaseCustomAccounting.RemoveLiquidityParams params) {
    setupssAMMHookValidState(e);

    mathint reserveOneBefore = ghostSsReserveOne128;

    _ssAMMHook.removeLiquidity(e, params);

    assert(reserveOneBefore - ghostSsReserveOne128 >= to_mathint(params.amount1Min),
        "a completed withdrawal pays no less currency1 than its owner asked for");
}

// SS-UT-14: a fixed-output swap the stable pool completes takes in at least one unit of the input currency.
rule utSsExactOutputSwapTakesSomeInput(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupssAMMHookValidState(e);
    require(params.amountSpecified > 0, "SCOPE: an exact output swap");

    bool zeroForOne = params.zeroForOne;
    mathint inBefore = zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint inAfter = zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    assert(inAfter > inBefore, "an exact output swap never hands over its output for nothing");
}

// SS-UT-15: the claimable rent shown for a holder is exactly what a settlement then pays that holder.
rule utSsClaimableRentIsWhatASettlementPays(env e, address holder) {
    setupssAMMHookValidState(e);

    uint256 shown = _ssAMMHook.claimableRent(e, holder);
    uint256 paid = _ssAMMHook.settleRent(e, holder);

    assert(paid == shown, "a settlement pays exactly the rent the view showed");
}
