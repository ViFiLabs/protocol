// A key v4's PoolManager can hand this hook: initialize refuses unsorted currencies, a tick spacing out of bounds
// and a fee above the cap that is not the dynamic flag before any hook runs, and calls only the hook the key names.

function ssKeyAsV4Dispatches(PoolIdLibrary.PoolKey key) returns bool {
    return to_mathint(key.currency0) < to_mathint(key.currency1)
        && to_mathint(key.tickSpacing) >= 1 && to_mathint(key.tickSpacing) <= 32767
        && (to_mathint(key.fee) <= 1000000 || to_mathint(key.fee) == 8388608) && key.hooks == _ssAMMHook;
}

// Puts back the persistent ghosts an opening writes, which a run `at` a saved storage does not restore.
function ssRestoreTheOpeningGhosts(address currencyZero, address currencyOne, mathint fee, mathint tickSpacing,
    address hooks, mathint scaleZero, mathint scaleOne, address opener)
{
    ghostSsPoolKeyCurrencyZero = currencyZero;
    ghostSsPoolKeyCurrencyOne = currencyOne;
    ghostSsPoolKeyFee24 = fee;
    ghostSsPoolKeyTickSpacing24 = tickSpacing;
    ghostSsPoolKeyHooks = hooks;
    ghostSsWadScaleZero64 = scaleZero;
    ghostSsWadScaleOne64 = scaleOne;
    ghostSsInitializer = opener;
}
