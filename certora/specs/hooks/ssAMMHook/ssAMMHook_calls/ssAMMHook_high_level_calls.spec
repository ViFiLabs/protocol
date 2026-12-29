// The hook's permission flags and replies, fee override, rent settlement, the payout and swap minima and a zero swap.
// Own file: by topic only.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-HL-50: the stable pool's hook asks the PoolManager to call it before every pool initialization.
rule hlSsHookAsksToBeCalledBeforeEveryInitialization(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeInitialize, "the hook asks to be called before a pool opens");
}

// SS-HL-51: the stable pool's hook asks the PoolManager to call it before every liquidity addition.
rule hlSsHookAsksToBeCalledBeforeEveryLiquidityAddition(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeAddLiquidity, "the hook asks to be called before a liquidity addition");
}

// SS-HL-52: the stable pool's hook asks the PoolManager to call it before every liquidity removal.
rule hlSsHookAsksToBeCalledBeforeEveryLiquidityRemoval(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeRemoveLiquidity, "the hook asks to be called before a liquidity removal");
}

// SS-HL-53: the stable pool's hook asks the PoolManager to call it before every swap.
rule hlSsHookAsksToBeCalledBeforeEverySwap(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeSwap, "the hook asks to be called before a swap");
}

// SS-HL-54: the stable pool's hook asks the PoolManager to apply the delta its swap callback returns.
rule hlSsHookAsksThePoolManagerToBookItsSwapDelta(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(permissions.beforeSwapReturnDelta, "the hook asks the PoolManager to honour its swap delta");
}

// SS-HL-55: no unimplemented callback is requested by the stable pool's hook.
rule hlSsHookAsksForNoCallbackItLeavesUnimplemented(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(!permissions.afterInitialize && !permissions.afterAddLiquidity && !permissions.afterRemoveLiquidity
        && !permissions.afterSwap && !permissions.beforeDonate && !permissions.afterDonate,
        "the hook asks for no callback it leaves unimplemented");
}

// SS-HL-56: the stable pool's hook claims no returned delta but its swap delta.
rule hlSsHookAsksForNoOtherReturnedDelta(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(!permissions.afterSwapReturnDelta && !permissions.afterAddLiquidityReturnDelta
        && !permissions.afterRemoveLiquidityReturnDelta,
        "the hook asks the PoolManager to honour no other returned delta");
}

// SS-HL-57: a stable pool swap overrides no pool fee, the pool charging none.
rule hlSsSwapOverridesNoFee(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupssAMMHookValidState(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    assert(feeOverride == 0, "a stable swap adds no fee to the pool's own");
}

// SS-HL-59: a swap the stable pool admits gets the reply the PoolManager accepts.
rule hlSsAdmittedSwapGetsTheAnswerThePoolManagerAccepts(env e, address sender, PoolIdLibrary.PoolKey key,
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

// SS-HL-60: settling a holder's rent leaves that holder nothing claimable.
rule hlSsSettleRentLeavesNothingClaimable(env e, address holder) {
    setupssAMMHookValidState(e);

    _ssAMMHook.settleRent(e, holder);

    assert(_ssAMMHook.claimableRent(e, holder) == 0, "right after a settlement no further rent is due to the holder");
}

// SS-HL-61: a payout completes only if its first currency's slice, paid or held, meets the minimum.
rule hlSsPayoutPaysAtLeastTheCurrencyZeroMinimum(env e, BaseCustomAccounting.RemoveLiquidityParams params) {
    setupssAMMHookValidState(e);

    mathint reserveZeroBefore = ghostSsReserveZero128;

    _ssAMMHook.removeLiquidity(e, params);

    assert(reserveZeroBefore - ghostSsReserveZero128 >= to_mathint(params.amount0Min),
        "a completed withdrawal's currency0 slice, paid or held, meets its owner's minimum");
}

// SS-HL-62: a payout completes only if its second currency's slice, paid or held, meets the minimum.
rule hlSsPayoutPaysAtLeastTheCurrencyOneMinimum(env e, BaseCustomAccounting.RemoveLiquidityParams params) {
    setupssAMMHookValidState(e);

    mathint reserveOneBefore = ghostSsReserveOne128;

    _ssAMMHook.removeLiquidity(e, params);

    assert(reserveOneBefore - ghostSsReserveOne128 >= to_mathint(params.amount1Min),
        "a completed withdrawal's currency1 slice, paid or held, meets its owner's minimum");
}

// SS-HL-63: a completed fixed-output swap pays the stable pool at least one unit of input.
rule hlSsExactOutputSwapTakesSomeInput(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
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

// SS-HL-64: a rent settlement pays a holder exactly the claimable rent shown for them.
rule hlSsClaimableRentIsWhatASettlementPays(env e, address holder) {
    setupssAMMHookValidState(e);
    require(holder != 0, "SCOPE: an account; the view shows the locked row at address zero no rent (claimableRent)");

    uint256 shown = _ssAMMHook.claimableRent(e, holder);
    uint256 paid = _ssAMMHook.settleRent(e, holder);

    assert(paid == shown, "a settlement pays exactly the rent the view showed");
}

// SS-HL-68: a swap that specifies zero pays out nothing from the stable pool.
rule hlSsAZeroAmountSwapPaysOutNothing(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupssAMMHookValidState(e);
    require(params.amountSpecified == 0, "SCOPE: a swap that specifies zero, which v4 refuses first");

    bool zeroForOne = params.zeroForOne;
    mathint outBefore = zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint outAfter = zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    assert(outAfter == outBefore, "the output leg's reserve keeps every unit for a zero amount");
}
