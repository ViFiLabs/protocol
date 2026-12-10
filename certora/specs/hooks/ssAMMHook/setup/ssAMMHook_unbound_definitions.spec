// The definitions of the ssAMMHook unbound spec, which imports this file.

// Whether the ssAMM hook's pool key holds exactly these five fields.
definition SS_POOL_KEY_IS(address currencyZero, address currencyOne, mathint fee, mathint tickSpacing,
    address hooks) returns bool =
    ghostSsPoolKeyCurrencyZero == currencyZero && ghostSsPoolKeyCurrencyOne == currencyOne
    && ghostSsPoolKeyFee24 == fee && ghostSsPoolKeyTickSpacing24 == tickSpacing && ghostSsPoolKeyHooks == hooks;

// Whether a key leg is a token: nonzero and none of the hook, the PoolManager and the core, which answer no
// decimals() of their own.
definition SS_IS_A_TOKEN_LEG(address leg, address poolManager) returns bool =
    leg != 0 && leg != _ssAMMHook && leg != poolManager && leg != ghostSsCore;
