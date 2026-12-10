import "setup/ViFiFactory_create_currency_ngn_point_definitions.spec";

// The alias the rules read stays here: an imported alias resolves only from a file whose name sorts later, and this
// file's name sorts before its definitions'.
using OracleGate as _Gate;

// --- unit_tests ---

// VF-UT-03: a completed createCurrency at the NGN point took the OracleGate as its rate source.
rule utVfACompletedCreationAtTheNgnPointTookTheOracleGate(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    assert(p.rateSource == _Gate, "the registered currency prices from the chain's gate");
}

// VF-UT-04: a completed createCurrency at the NGN point took a hook whose amplification is the signed one.
rule utVfACompletedCreationAtTheNgnPointTookTheSignedAmplification(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    assert(ghostVfNgnAmplification[p.ssammHook] == p.ssammA, "the pool's curve runs on what the Issuer signed");
}

// --- reachability ---

// VF-RC-02: createCurrency can return at the NGN point.
rule rcVfCreateCurrencyCanReturnAtTheNgnPoint(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    satisfy(true, "the admission runs through to its registration");
}
