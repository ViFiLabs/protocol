// A swap pays out at most the curve's output and charges at least its input, at each token's scale. Own file: its own definitions.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_high_level_swap_rounding_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-HL-69: a swap pays at most the curve's output and charges at least its input.
// NOTE: The curve's amounts are the scene's own d and y, composed as the swap composes them, before its rounding.
rule hlSsASwapRoundsItsOutputDownAndItsInputUp(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    bool zeroForOne = params.zeroForOne;
    mathint scaleIn = zeroForOne ? ghostSsWadScaleZero64 : ghostSsWadScaleOne64;
    mathint scaleOut = zeroForOne ? ghostSsWadScaleOne64 : ghostSsWadScaleZero64;
    mathint inBefore = zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outBefore = zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    mathint curve = ssCurveWad(params.amountSpecified, inBefore * scaleIn, outBefore * scaleOut, scaleIn, scaleOut);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint inAfter = zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outAfter = zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    assert(params.amountSpecified < 0 => (outBefore - outAfter) * scaleOut <= curve,
        "the output paid never passes what the curve gives");
    assert(params.amountSpecified >= 0 => (inAfter - inBefore) * scaleIn >= curve,
        "the input charged never falls short of what the curve asks");
}
