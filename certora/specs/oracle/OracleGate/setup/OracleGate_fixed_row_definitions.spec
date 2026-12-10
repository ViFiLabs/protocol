// The fixed gate row's valid state, which the fixed code's twins and re-runs require on top of the properties' own.

// The band within the budget, and a waiting print signed after the live one, due after it and held only by a registered
// currency: four proved invariants, declared in the two valid-state specs every caller of this function imports.
function requireOracleGateFixedRowFacts(env e) {
    requireInvariant registeredBandWithinMoveBudget(e);
    requireInvariant pendingPrintSignedAfterTheLiveOne(e);
    requireInvariant pendingDeadlineAfterTheLiveClock(e);
    requireInvariant unregisteredCurrencyHoldsNoPendingPrint(e);
}

// The properties' valid-state setup with the fixed row's facts on top: the setup every fixed-code twin starts from.
function setupOracleGateFixedValidState(env e) {
    setupOracleGateValidState(e);
    requireOracleGateFixedRowFacts(e);
}
