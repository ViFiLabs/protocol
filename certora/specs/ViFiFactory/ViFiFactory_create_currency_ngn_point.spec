import "setup/ViFiFactory_create_currency_ngn_point_definitions.spec";

// The alias the rules read stays here: an imported alias resolves only from a file whose name sorts later, and this
// file's name sorts before its definitions'.
using OracleGate as _Gate;

// --- high_level ---

// VF-HL-03: ⭐ with the client's config, NGN's creation completes only on a hook of the signed amplification.
rule hlVfACompletedCreationAtTheNgnPointTookTheSignedAmplification(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    assert(ghostVfNgnAmplification[p.ssammHook] == p.ssammA, "the pool's curve runs on what the Issuer signed");
}

// --- reachability ---

// VF-RC-02: with the client's config, NGN's creation can complete.
// NOTE: The example's start is not real: it is 1970 and the first pool opens at price 0. The claim needs neither.
rule rcVfCreateCurrencyCanReturnAtTheNgnPoint(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    satisfy(true, "the admission runs through to its registration");
}
