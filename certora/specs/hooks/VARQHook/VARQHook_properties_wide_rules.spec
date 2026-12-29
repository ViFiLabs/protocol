// Unimplemented callbacks fail, exactly four flags are set, and the hook can answer its permission set. Own file: its own definitions.

import "VARQHook_valid_state.spec";
import "setup/VARQHook_solo.spec";
import "setup/VARQHook_properties_wide_rules_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVARQHookModels() {
    setupVARQHookNeighbours();
}

// VA-AC-05: the VARQ hook refuses every call of a pool callback it does not implement.
// NOTE: The family: afterInitialize, beforeRemoveLiquidity, afterAddLiquidity, afterRemoveLiquidity, afterSwap,
// beforeDonate and afterDonate.
rule acVaEveryCallbackTheHookDoesNotImplementRefusesEveryCall(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    setupVARQHookValidState(e);

    bool unimplemented = VA_UNIMPLEMENTED_CALLBACK(f);

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(unimplemented => reverted, "a callback the hook does not implement completes for no caller");
}

// VA-RC-05: the PoolManager's own afterSwap call can be refused by the VARQ hook.
rule rcVaThePoolManagersAfterSwapCallMeetsTheHooksRefusal(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, BalanceDeltaLibrary.BalanceDelta delta, bytes hookData)
{
    setupVARQHookValidState(e);
    require(e.msg.sender == _VARQHook.poolManager(), "SCOPE: the PoolManager's own call, past its gate");

    _VARQHook.afterSwap@withrevert(e, sender, key, params, delta, hookData);

    satisfy(lastReverted, "the PoolManager reaches a callback the hook leaves unimplemented and is refused");
}

// VA-HL-15: of the fourteen permission flags, the VARQ hook sets exactly its four.
// NOTE: The four: beforeInitialize, beforeAddLiquidity, beforeSwap and beforeSwapReturnDelta.
rule hlVaHookAsksForItsWholePermissionSetAndNothingElse(env e) {
    setupVARQHookValidState(e);

    Hooks.Permissions permissions = _VARQHook.getHookPermissions(e);

    assert(vaPermissionSetIsTheHooksOwn(permissions), "the hook asks for its four flags and for none of the others");
}

// VA-RC-06: the VARQ hook can answer its whole permission set from the valid state.
rule rcVaHookCanAnswerItsWholePermissionSet(env e) {
    setupVARQHookValidState(e);

    Hooks.Permissions permissions = _VARQHook.getHookPermissions(e);

    satisfy(vaPermissionSetIsTheHooksOwn(permissions), "the hook's whole permission set is read in one call");
}
