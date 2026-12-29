// Unimplemented callbacks fail, exactly four flags are set, and the hook can answer its permission set. Own file: its own definitions.

import "setup/vpAMMHook_base.spec";
import "setup/vpAMMHook_solo.spec";
import "setup/vpAMMHook_properties_wide_rules_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupvpAMMHookModels() {
    setupvpAMMHookNeighbours();
}

// VP-AC-02: the vpAMM hook refuses any caller of a pool callback it does not implement.
// NOTE: The family: afterInitialize, beforeRemoveLiquidity, afterAddLiquidity, afterRemoveLiquidity, afterSwap and
// afterDonate.
rule acVpEveryCallbackTheHookDoesNotImplementRefusesEveryCall(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VP(f) } {
    setupvpAMMHook(e);

    bool unimplemented = VP_UNIMPLEMENTED_CALLBACK(f);

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(unimplemented => reverted, "a callback the hook does not implement completes for no caller");
}

// VP-RC-04: the PoolManager's own after-swap call can reach the vpAMM hook and be refused.
rule rcVpThePoolManagersAfterSwapCallMeetsTheHooksRefusal(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, BalanceDeltaLibrary.BalanceDelta delta, bytes hookData)
{
    setupvpAMMHook(e);
    require(e.msg.sender == _vpAMMHook.poolManager(e), "SCOPE: the PoolManager's own call, past its gate");

    _vpAMMHook.afterSwap@withrevert(e, sender, key, params, delta, hookData);

    satisfy(lastReverted, "the PoolManager reaches a callback the hook leaves unimplemented and is refused");
}

// VP-HL-12: of fourteen permission flags, the vpAMM hook sets its own four and no other.
// NOTE: The four: beforeInitialize, beforeAddLiquidity, beforeSwap and beforeDonate.
rule hlVpHookAsksForItsWholePermissionSetAndNothingElse(env e) {
    setupvpAMMHook(e);

    Hooks.Permissions permissions = _vpAMMHook.getHookPermissions(e);

    assert(vpPermissionSetIsTheHooksOwn(permissions), "the hook asks for its four flags and for none of the others");
}

// VP-RC-05: the vpAMM hook can answer its whole permission set.
rule rcVpHookCanAnswerItsWholePermissionSet(env e) {
    setupvpAMMHook(e);

    Hooks.Permissions permissions = _vpAMMHook.getHookPermissions(e);

    satisfy(vpPermissionSetIsTheHooksOwn(permissions), "the hook's whole permission set is read in one call");
}
