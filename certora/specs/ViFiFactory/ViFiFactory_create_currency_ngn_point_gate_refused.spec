import "setup/ViFiFactory_create_currency_ngn_point_definitions.spec";

// The alias the rule reads stays here, as in the NGN point's rule file: an imported alias resolves only from a file
// whose name sorts later.
using OracleGate as _Gate;

// --- reverts ---

// VF-RV-04: ⭐ with the client's config, NGN's creation refuses any rate source but the OracleGate.
// NOTE: The completed creation's rule turned around: the door checks the rate source before any pool opens.
rule rvVfACreationAtTheNgnPointWithAnotherRateSourceIsRefused(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);
    require(p.rateSource != _Gate, "SCOPE: the creation names a rate source other than the gate");

    createCurrency@withrevert(e, p);

    assert(lastReverted, "a creation naming another rate source never completes");
}
