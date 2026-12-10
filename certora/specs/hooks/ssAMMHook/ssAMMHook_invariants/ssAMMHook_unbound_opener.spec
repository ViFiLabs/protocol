// The pool admits one opener only: of two distinct senders from one state, one is refused. Own file: its own definitions.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_unbound_definitions.spec";
import "../setup/ssAMMHook_unbound_opener_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SCOPE: the binding state is free, so a hook before initialize, before bindCurrency and bound all start here
override function setupssAMMHookBindMode() {
}

// --- reverts ---

// SS-RV-37: the ssAMM pool admits one opener only: of two distinct senders, from one state, one is refused.
rule rvSsThePoolAdmitsOneOpenerOnly(env e1, env e2, address s1, address s2, PoolIdLibrary.PoolKey key1,
    PoolIdLibrary.PoolKey key2, uint160 p1, uint160 p2)
{
    setupssAMMHook(e1);
    address poolManager = _ssAMMHook.poolManager();
    bool admissible = e1.msg.value == 0 && e2.msg.value == 0
        && e1.msg.sender == poolManager && e2.msg.sender == poolManager && ghostSsPoolKeyHooks == 0
        && SS_IS_A_TOKEN_LEG(key1.currency0, poolManager) && SS_IS_A_TOKEN_LEG(key1.currency1, poolManager)
        && SS_IS_A_TOKEN_LEG(key2.currency0, poolManager) && SS_IS_A_TOKEN_LEG(key2.currency1, poolManager)
        && key1.currency0 != _HelperCVL && key1.currency1 != _HelperCVL
        && key2.currency0 != _HelperCVL && key2.currency1 != _HelperCVL;
    require(ssKeyAsV4Dispatches(key1) && ssKeyAsV4Dispatches(key2),
        "TRUSTED: v4's initialize checks currency order, spacing range and fee, then calls only the hook a key names");

    address currencyZero = ghostSsPoolKeyCurrencyZero;
    address currencyOne = ghostSsPoolKeyCurrencyOne;
    mathint fee = ghostSsPoolKeyFee24;
    mathint tickSpacing = ghostSsPoolKeyTickSpacing24;
    address hooks = ghostSsPoolKeyHooks;
    mathint scaleZero = ghostSsWadScaleZero64;
    mathint scaleOne = ghostSsWadScaleOne64;
    address opener = ghostSsInitializer;
    storage init = lastStorage;

    _ssAMMHook.beforeInitialize@withrevert(e1, s1, key1, p1) at init;
    bool reverted1 = lastReverted;

    ssRestoreTheOpeningGhosts(currencyZero, currencyOne, fee, tickSpacing, hooks, scaleZero, scaleOne, opener);
    _ssAMMHook.beforeInitialize@withrevert(e2, s2, key2, p2) at init;
    bool reverted2 = lastReverted;

    assert(admissible && s1 != s2 => reverted1 || reverted2, "the ssAMM pool admits one opener only");
}
