// The definitions of the VARQHook unbound spec, which imports this file.

// Whether the VARQ hook's bound key holds exactly these five fields.
definition VA_BOUND_KEY_IS(address currencyZero, address currencyOne, mathint fee, mathint tickSpacing,
    address hooks) returns bool =
    ghostVaBoundKeyCurrencyZero == currencyZero && ghostVaBoundKeyCurrencyOne == currencyOne
    && ghostVaBoundKeyFee24 == fee && ghostVaBoundKeyTickSpacing24 == tickSpacing && ghostVaBoundKeyHooks == hooks;
