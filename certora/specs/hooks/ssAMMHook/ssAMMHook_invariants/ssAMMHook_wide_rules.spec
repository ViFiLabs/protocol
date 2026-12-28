// Unimplemented callbacks fail, exactly five flags are set, only the core gets through core-only entries. Own file: its own definitions.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_wide_rules_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-AC-11: the stable pool refuses every call of a pool callback it does not implement.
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
    require(ssNoEtherSent(e), "SCOPE: the PoolManager sends no ether with a callback");

    _ssAMMHook.afterSwap@withrevert(e, sender, key, params, delta, hookData);

    satisfy(lastReverted, "the PoolManager reaches a callback the hook leaves unimplemented and is refused");
}

// SS-HL-72: the stable pool sets exactly its five permission flags and leaves the other nine off.
// NOTE: The five: beforeInitialize, beforeAddLiquidity, beforeRemoveLiquidity, beforeSwap, beforeSwapReturnDelta.
rule hlSsHookAsksForItsWholePermissionSetAndNothingElse(env e) {
    setupssAMMHookValidState(e);

    Hooks.Permissions permissions = _ssAMMHook.getHookPermissions(e);

    assert(ssPermissionSetIsTheHooksOwn(permissions), "the hook asks for its five flags and for none of the others");
}

// SS-AC-12: only the bound protocol gets through any of the stable pool's six protocol-only functions.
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

// SS-RC-27: a deposit by a caller other than the bound protocol can be refused.
rule rcSsADepositFromACallerOtherThanTheCoreMeetsItsGate(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);
    require(e.msg.sender != ghostSsCore, "SCOPE: a caller other than the bound core");

    _ssAMMHook.addLiquidity@withrevert(e, params);

    satisfy(lastReverted, "a caller other than the core reaches a core-only entry and is refused");
}
