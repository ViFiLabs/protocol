// The core and the PoolManager as models, for the solo scene.

import "ssAMMHook_base.spec";
import "../../../MetaVifi/setup/core/MetaVifi_cvl.spec";
import "../../../shared/models/PoolManager_cvl.spec";
import "../../../shared/models/PoolManager_removal_tie_none.spec";

methods {
    function ssAMMHookHarness.poolManager() external returns (address) envfree;
    function ssAMMHookHarness.metaVifiAtDeployExt() external returns (address) envfree;
}

function setupssAMMHookNeighbours() {
    address pm = _ssAMMHook.poolManager();
    require(pm != _ssAMMHook && pm != _HelperCVL && ghostSsCore != _ssAMMHook && ghostSsCore != pm,
        "TRUSTED: the deployment wires the PoolManager and the core as contracts other than this hook");
    address deployCore = _ssAMMHook.metaVifiAtDeployExt();
    require(deployCore != _ssAMMHook && deployCore != pm && deployCore != _HelperCVL,
        "TRUSTED: the deployment names the core, a contract other than this hook, the PoolManager and the helper");
    require(ghostSsPoolKeyHooks == 0
        || (ghostSsPoolKeyCurrencyZero != _ssAMMHook && ghostSsPoolKeyCurrencyZero != pm
        && ghostSsPoolKeyCurrencyZero != ghostSsCore && ghostSsPoolKeyCurrencyZero != _HelperCVL
        && ghostSsPoolKeyCurrencyOne != _ssAMMHook && ghostSsPoolKeyCurrencyOne != pm
        && ghostSsPoolKeyCurrencyOne != ghostSsCore && ghostSsPoolKeyCurrencyOne != _HelperCVL),
        "TRUSTED: once bound, the factory's pool key names two tokens, neither the hook, the PoolManager nor the core");
    setupMetaVifiCvl();
    setupPoolManager(pm);
    // A pool the factory opened is initialized; before the hook is bound there is no such pool yet.
    if (ghostSsPoolKeyHooks != 0) {
        setupPoolManagerPoolInitialized(pm, ghostSsPoolKeyCurrencyZero, ghostSsPoolKeyCurrencyOne,
            require_uint24(ghostSsPoolKeyFee24), require_int24(ghostSsPoolKeyTickSpacing24), ghostSsPoolKeyHooks);
    }
}

// The swap path runs inside the swapper's lock; bindCurrency and the rent doors may run outside one, so the scene
// setup does not assume it.
function setupssAMMHookInSwap() {
    setupPoolManagerUnlocked(_ssAMMHook.poolManager());
}
