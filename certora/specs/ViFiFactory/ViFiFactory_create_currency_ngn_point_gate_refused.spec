import "setup/ViFiFactory_create_currency_ngn_point_definitions.spec";

// The alias the rule reads stays here, as in the NGN point's rule file: an imported alias resolves only from a file
// whose name sorts later.
using OracleGate as _Gate;

// --- unit_tests ---

// VF-UT-03a: at the NGN point, a creation that names a rate source other than the OracleGate never completes.
// NOTE: The completed creation's rule turned around: the door checks the rate source before any pool opens.
rule utVfACreationAtTheNgnPointWithAnotherRateSourceIsRefused(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);
    require(p.rateSource != _Gate, "SCOPE: the creation names a rate source other than the gate");

    createCurrency@withrevert(e, p);

    assert(lastReverted, "a creation naming another rate source never completes");
}
