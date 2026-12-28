// Binding the hook and opening its pool: who may, what then stays put, which openings it admits. Own file: its own bind mode setup.

import "VARQHook_valid_state.spec";
import "setup/VARQHook_solo.spec";
import "setup/VARQHook_unbound_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVARQHookModels() {
    setupVARQHookNeighbours();
}

// SCOPE: the binding state is free, so the binders run their first write
override function setupVARQHookBindMode() {
}

// The bound key's pack, proved here through the first write of beforeInitialize.
use invariant boundKeyChargesNoPoolFee;
use invariant boundKeyNamesThisHook;
use invariant boundKeyTradesUsdc;

// --- variable_transitions ---

// VA-VT-01: once the VARQ hook is bound to a pool key, no call moves that key.
rule vtVaBoundKeyIsWrittenOnlyWhileUnset(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    setupVARQHook(e);
    requireVARQHookCallbackInSwap(e, f);

    address currencyZeroBefore = ghostVaBoundKeyCurrencyZero;
    address currencyOneBefore = ghostVaBoundKeyCurrencyOne;
    mathint feeBefore = ghostVaBoundKeyFee24;
    mathint tickSpacingBefore = ghostVaBoundKeyTickSpacing24;
    address hooksBefore = ghostVaBoundKeyHooks;

    f(e, args);

    assert(hooksBefore != 0
        => VA_BOUND_KEY_IS(currencyZeroBefore, currencyOneBefore, feeBefore, tickSpacingBefore, hooksBefore),
        "a pool key the hook is bound to never changes");
}

// VA-VT-02: once the VARQ hook is bound to a currency id, no call moves that id.
rule vtVaCurrencyIdIsWrittenOnlyWhileUnbound(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    setupVARQHook(e);
    requireVARQHookCallbackInSwap(e, f);

    bytes32 idBefore = ghostVaCurrencyId;

    f(e, args);

    assert(idBefore != to_bytes32(0) => ghostVaCurrencyId == idBefore, "a currency id once bound never changes");
}

// VA-VT-03: the currency id of the VARQ hook moves only through binding.
rule vtVaCurrencyIdMovesOnlyThroughBind(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    setupVARQHook(e);
    requireVARQHookCallbackInSwap(e, f);

    bytes32 idBefore = ghostVaCurrencyId;

    f(e, args);

    assert(ghostVaCurrencyId != idBefore => f.selector == sig:bind(bytes32).selector,
        "no entry but bind sets the hook's currency id");
}

// VA-VT-04: the pool key of the VARQ hook moves only through the pool's opening.
rule vtVaBoundKeyMovesOnlyThroughBeforeInitialize(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    setupVARQHook(e);
    requireVARQHookCallbackInSwap(e, f);

    address currencyZeroBefore = ghostVaBoundKeyCurrencyZero;
    address currencyOneBefore = ghostVaBoundKeyCurrencyOne;
    mathint feeBefore = ghostVaBoundKeyFee24;
    mathint tickSpacingBefore = ghostVaBoundKeyTickSpacing24;
    address hooksBefore = ghostVaBoundKeyHooks;

    f(e, args);

    bool keyMoved = !VA_BOUND_KEY_IS(currencyZeroBefore, currencyOneBefore, feeBefore, tickSpacingBefore,
        hooksBefore);
    assert(keyMoved => f.selector == sig:beforeInitialize(address, PoolIdLibrary.PoolKey, uint160).selector,
        "no entry but beforeInitialize sets the hook's pool key");
}

// --- reachability ---

// VA-RC-03: the protocol's factory can bind an unbound VARQ hook to a currency.
rule rcVaTheFactoryCanBindTheCurrencyId(env e, bytes32 id) {
    setupVARQHook(e);

    require(e.msg.sender == _VARQCoreStub.factory(), "SCOPE: the core's factory binds the hook");

    _VARQHook.bind(e, id);

    satisfy(ghostVaCurrencyId == id && id != to_bytes32(0), "the factory can bind the hook to its currency");
}

// VA-RC-04: the PoolManager can open the factory's VARQ pool, the hook recording the given key.
rule rcVaThePoolManagerCanOpenThePoolForTheFactory(env e, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96) {
    setupVARQHook(e);

    requireVARQHookKeyNamesThisHook(key.hooks);
    require(key.currency0 != key.currency1, "SCOPE: the key pairs two distinct currencies");

    bytes4 answer = _VARQHook.beforeInitialize(e, _VARQCoreStub.factory(), key, sqrtPriceX96);

    satisfy(answer == to_bytes4(sig:beforeInitialize(address, PoolIdLibrary.PoolKey, uint160).selector)
        && VA_BOUND_KEY_IS(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks),
        "the factory can open the VARQ pool and the hook binds its key");
}

// --- reverts ---

// VA-RV-10: without ether, binding the VARQ hook fails exactly for non-factory callers or a bound hook.
rule rvVaBindRefusesIffNotTheFactoryOrAlreadyBound(env e, bytes32 id) {
    setupVARQHook(e);

    bool callerNotFactory = e.msg.sender != _VARQCoreStub.factory();
    bool alreadyBound = ghostVaCurrencyId != to_bytes32(0);

    _VARQHook.bind@withrevert(e, id);
    bool reverted = lastReverted;

    assert(reverted <=> (callerNotFactory || alreadyBound), "only the factory binds, and only a hook not yet bound");
}

// VA-RV-11: the VARQ hook admits exactly the factory's first fee-free USDC pool, forwarded by the PoolManager.
rule rvVaBeforeInitializeRefusesIffNotTheFactorysFirstVarqKey(env e, address sender, PoolIdLibrary.PoolKey key,
    uint160 sqrtPriceX96)
{
    setupVARQHook(e);

    address usdc = _VARQHook.usdc();
    bool callerNotPoolManager = e.msg.sender != _VARQHook.poolManager();
    bool initializerNotFactory = sender != _VARQCoreStub.factory();
    bool alreadyInitialized = ghostVaBoundKeyHooks != 0;
    bool keyNotVarq = key.fee != 0 || (key.currency0 != usdc && key.currency1 != usdc);

    _VARQHook.beforeInitialize@withrevert(e, sender, key, sqrtPriceX96);
    bool reverted = lastReverted;

    assert(reverted <=> (callerNotPoolManager || initializerNotFactory || alreadyInitialized || keyNotVarq),
        "one fee free USDC pool opens, for the factory through the PoolManager");
}

// --- access_control ---

// VA-AC-02: only the protocol's factory moves the currency id of the VARQ hook.
rule acVaOnlyTheFactoryBindsTheCurrencyId(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    setupVARQHook(e);
    requireVARQHookCallbackInSwap(e, f);

    address factory = _VARQCoreStub.factory();
    bytes32 idBefore = ghostVaCurrencyId;

    f(e, args);

    assert(ghostVaCurrencyId != idBefore => e.msg.sender == factory, "no caller but the factory sets the currency id");
}

// VA-AC-03: only the PoolManager moves the pool key of the VARQ hook.
rule acVaOnlyThePoolManagerMovesTheBoundKey(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    setupVARQHook(e);
    requireVARQHookCallbackInSwap(e, f);

    address poolManager = _VARQHook.poolManager();
    address currencyZeroBefore = ghostVaBoundKeyCurrencyZero;
    address currencyOneBefore = ghostVaBoundKeyCurrencyOne;
    mathint feeBefore = ghostVaBoundKeyFee24;
    mathint tickSpacingBefore = ghostVaBoundKeyTickSpacing24;
    address hooksBefore = ghostVaBoundKeyHooks;

    f(e, args);

    bool keyMoved = !VA_BOUND_KEY_IS(currencyZeroBefore, currencyOneBefore, feeBefore, tickSpacingBefore,
        hooksBefore);
    assert(keyMoved => e.msg.sender == poolManager, "no caller but the PoolManager sets the hook's pool key");
}

// VA-AC-04: a pool initialization moves the VARQ hook's pool key only when made for the factory.
rule acVaOnlyTheFactoryOpensThePool(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    setupVARQHook(e);
    requireVARQHookCallbackInSwap(e, f);

    address factory = _VARQCoreStub.factory();
    address currencyZeroBefore = ghostVaBoundKeyCurrencyZero;
    address currencyOneBefore = ghostVaBoundKeyCurrencyOne;
    mathint feeBefore = ghostVaBoundKeyFee24;
    mathint tickSpacingBefore = ghostVaBoundKeyTickSpacing24;
    address hooksBefore = ghostVaBoundKeyHooks;
    bool opening = f.selector == sig:beforeInitialize(address, PoolIdLibrary.PoolKey, uint160).selector;

    // The forwarded sender exists only on beforeInitialize, so that entry is called with its arguments in view.
    address initializer;
    if (opening) {
        PoolIdLibrary.PoolKey key;
        uint160 sqrtPriceX96;
        _VARQHook.beforeInitialize(e, initializer, key, sqrtPriceX96);
    } else {
        f(e, args);
    }

    bool keyMoved = !VA_BOUND_KEY_IS(currencyZeroBefore, currencyOneBefore, feeBefore, tickSpacingBefore,
        hooksBefore);
    assert(opening && keyMoved => initializer == factory, "only the factory's initialization sets the hook's key");
}
