// A completed creation at the NGN point found the gate fresh and bound. Own file: its scene's dispatch list.

import "setup/ViFiFactory_create_currency_ngn_point_gate_checks_definitions.spec";

// The alias the rules read stays here: an imported alias resolves only from a file whose name sorts later, and this
// file's name sorts before its definitions'.
using OracleGate as _Gate;

// --- unit_tests ---

// VF-UT-06: a completed createCurrency at the NGN point found the gate's rate fresh and its proof request bound.
// NOTE: The gate is read after the creation, at its block: the creation writes nothing the gate keeps.
rule utVfACompletedCreationAtTheNgnPointFoundTheGateFreshAndBound(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);
    bytes32 id = keccak256(p.currencyName);

    createCurrency(e, p);

    assert(!_Gate.isStale(e, id), "a currency goes live only on a fresh rate");
    assert(_Gate.isBound(e, id), "a currency goes live only once its proof request is bound");
}

// --- reachability ---

// VF-RC-05: createCurrency can return at the NGN point with the gate's own staleness and binding answers.
rule rcVfCreateCurrencyCanReturnAtTheNgnPointWithTheGatesOwnChecks(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    satisfy(true, "the admission runs through to its registration");
}
