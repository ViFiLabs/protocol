// The stored date policy the dated publication rules start from. Apart from the date reader's model, which every conf
// takes: this helper needs OracleZk's valid state.

// The pinned request's date policy as registerProofRequest, a request's only writer, stores it, on a chain's clock.
// Without it the scene's free storage gives publishRate two reverts no chain has: a date format outside the enum
// (the request's copy to memory refuses it) and a source age above the clock (the error argument of _observedAt's
// age check, built even when the check passes, underflows).
function ozRequireRegisteredDatePolicy(env e) {
    // SAFE: the getter loads the stored format as publishRate does; registerProofRequest takes a typed format, which
    // ABI decoding refuses outside the enum, so the read-back drops no state a chain can have.
    DataTypes.SourceDateFormat formatRead; uint64 maxSourceAgeRead;
    formatRead, maxSourceAgeRead = _OracleZk.sourceDatePolicy(e, ghostOzCurrencyId);
    requireInvariant storedRequestSourceAgeWithinItsLimits(e);
    require(to_mathint(e.block.timestamp) > to_mathint(_OracleZk.MAX_SOURCE_AGE_LIMIT()),
        "SAFE: every chain's clock is past 14 days");
}
