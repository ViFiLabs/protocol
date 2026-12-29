// The helper functions of the VARQHook valid state spec, which imports this file.

function requireVARQHookInvariants(env e) {
    requireInvariant boundKeyChargesNoPoolFee(e);
    requireInvariant boundKeyNamesThisHook(e);
    requireInvariant boundKeyTradesUsdc(e);
}

function setupVARQHookValidState(env e) {
    setupVARQHook(e);
    requireVARQHookInvariants(e);
}

function SETUP_VA(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupVARQHook(e);
}

function SETUP_FULL_VA(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupVARQHook(e);
    requireVARQHookInvariants(e);
}

// The hook field of a key the PoolManager hands to beforeInitialize: the hook never reads it itself.
function requireVARQHookKeyNamesThisHook(address keyHooks) {
    require(keyHooks == _VARQHook, "TRUSTED: the PoolManager calls the hook its key names");
}
