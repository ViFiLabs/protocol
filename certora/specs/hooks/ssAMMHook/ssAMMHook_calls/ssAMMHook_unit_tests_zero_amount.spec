// A swap that specifies zero pays out nothing from the stable pool. Own file: by topic only.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-UT-21: a swap that specifies zero pays out nothing from the stable pool.
rule utSsAZeroAmountSwapPaysOutNothing(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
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
