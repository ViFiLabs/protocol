// The VARQ hook as the core reads it at registration, for a scene that compiles no VARQHook.

import "../../ssAMMHook/setup/ssAMMHook_cvl.spec";

// Declared by both attachments of the hook, so this model and the real hook's floor cannot meet in one scene.
persistent ghost bool ghostVaModeMarker;

// Binds the VARQ hook a registered currency names to the key it bound.
function setupVARQHookCVL(address h, address core, address currency0, address currency1, mathint fee,
    mathint tickSpacing)
{
    require(h != 0 && h != core && h != currency0 && h != currency1,
        "TRUSTED: the hook is apart from the core and its legs");
    require(ghostSsCvlKeyCurrency0[h] == currency0 && ghostSsCvlKeyCurrency1[h] == currency1
        && ghostSsCvlKeyFee24[h] == fee && ghostSsCvlKeyTickSpacing24[h] == tickSpacing && ghostSsCvlKeyHooks[h] == h,
        "TRUSTED: a genuine VARQ hook reports its key");
}
