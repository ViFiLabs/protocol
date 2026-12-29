import "VARQHook_LinkedMetaVifi_base.spec";

// A swap the PoolManager forwards to the VARQ hook, on the one key the hook admitted at initialize, which it never
// checks: the factory's pool over the core's USDC and the FT.
function setupVARQHookLinkedMetaVifiSwap(PoolIdLibrary.PoolKey key) {
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    require(key.currency0 == ghostVaBoundKeyCurrencyZero && key.currency1 == ghostVaBoundKeyCurrencyOne
        && to_mathint(key.fee) == ghostVaBoundKeyFee24 && to_mathint(key.tickSpacing) == ghostVaBoundKeyTickSpacing24
        && key.hooks == ghostVaBoundKeyHooks,
        "TRUSTED: the PoolManager swaps only initialized pools; the hook admits one key (VARQHook._beforeInitialize)");
    require((ghostVaBoundKeyCurrencyZero == usdc && ghostVaBoundKeyCurrencyOne == ft)
        || (ghostVaBoundKeyCurrencyZero == ft && ghostVaBoundKeyCurrencyOne == usdc),
        "TRUSTED: the factory opens the VARQ pool over the core's USDC and the FT (ViFiFactory._openVARQ)");
}
