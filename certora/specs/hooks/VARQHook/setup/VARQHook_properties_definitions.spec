// The definitions and helper functions of the VARQHook properties spec, which imports this file.

// A swap the PoolManager forwards to the VARQ hook, inside the swapper's lock, on the one key the hook admitted at
// initialize, which it never checks.
function vaRequireSwapOnTheBoundPool(PoolIdLibrary.PoolKey key) {
    require(key.currency0 == ghostVaBoundKeyCurrencyZero && key.currency1 == ghostVaBoundKeyCurrencyOne
        && to_mathint(key.fee) == ghostVaBoundKeyFee24 && to_mathint(key.tickSpacing) == ghostVaBoundKeyTickSpacing24
        && key.hooks == ghostVaBoundKeyHooks,
        "TRUSTED: the PoolManager swaps the one pool this hook opened");
    setupVARQHookInSwap();
}

// Whether the specified leg of a returned swap delta is booked on currency0, as v4 maps the two legs onto the pool's
// currencies: the specified currency is currency0 exactly when the direction and the exact input flag agree.
definition VA_SPECIFIED_ON_CURRENCY_ZERO(bool zeroForOne, bool exactIn) returns bool = zeroForOne == exactIn;

// The hook's ten pool callbacks: every entry but bind and varqCallback, whose callers are the factory and the core.
// Named by selector: no selector free form keeps the core out of beforeSwap.
definition VA_POOL_CALLBACK(method f) returns bool =
    f.selector != sig:bind(bytes32).selector
    && f.selector != sig:varqCallback(bytes32, address, uint256, bytes).selector;
