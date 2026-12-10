// Unimplemented callbacks fail, exactly five flags are set, only the core gets through core-only entries. Own file: its own definitions.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_wide_rules_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-AC-11: the ssAMM hook refuses every call of a pool callback it does not implement, whoever makes it.
// NOTE: The family: afterInitialize, afterAddLiquidity, afterRemoveLiquidity, afterSwap, beforeDonate, afterDonate.
rule acSsEveryCallbackTheHookDoesNotImplementRefusesEveryCall(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    bool unimplemented = SS_UNIMPLEMENTED_CALLBACK(f);

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(unimplemented => reverted, "a callback the hook does not implement completes for no caller");
}

// SS-RC-25: the PoolManager's own call of afterSwap can reach the ssAMM hook and be refused there.
rule rcSsThePoolManagersAfterSwapCallMeetsTheHooksRefusal(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, BalanceDeltaLibrary.BalanceDelta delta, bytes hookData)
{
    setupssAMMHookValidState(e);
    require(e.msg.sender == _ssAMMHook.poolManager(), "SCOPE: the PoolManager's own call, past its gate");

    _ssAMMHook.afterSwap@withrevert(e, sender, key, params, delta, hookData);

    satisfy(lastReverted, "the PoolManager reaches a callback the hook leaves unimplemented and is refused");
}

// SS-UT-25: of the fourteen hook permission flags, the ssAMM hook sets exactly its five and leaves nine off.
// NOTE: The five: beforeInitialize, beforeAddLiquidity, beforeRemoveLiquidity, beforeSwap, beforeSwapReturnDelta.
rule utSsHookAsksForItsWholePermissionSetAndNothingElse(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(ssPermissionSetIsTheHooksOwn(permissions), "the hook asks for its five flags and for none of the others");
}

// SS-AC-12: no caller but the bound core gets through any of the ssAMM hook's six core-only entries.
// NOTE: The six: addLiquidity, requestRemoveLiquidity, removeLiquidity, claimBook, sweep and settleRent.
rule acSsACallerOtherThanTheCoreIsRefusedAtEveryCoreOnlyEntry(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    bool coreOnly = SS_CORE_ONLY_ENTRY(f);
    bool callerNotCore = e.msg.sender != ghostSsCore;

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(coreOnly && callerNotCore => reverted, "a core-only entry completes for the bound core alone");
}

// SS-RC-27: a deposit from a caller other than the bound core can reach the ssAMM hook's core gate and fail.
rule rcSsADepositFromACallerOtherThanTheCoreMeetsItsGate(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);
    require(e.msg.sender != ghostSsCore, "SCOPE: a caller other than the bound core");

    _ssAMMHook.addLiquidity@withrevert(e, params);

    satisfy(lastReverted, "a caller other than the core reaches a core-only entry and is refused");
}
