// A completed creation at the NGN point found the gate fresh and bound. Own file: its scene's dispatch list.

import "setup/ViFiFactory_create_currency_ngn_point_gate_checks_definitions.spec";

// The alias the rules read stays here: an imported alias resolves only from a file whose name sorts later, and this
// file's name sorts before its definitions'.
using OracleGate as _Gate;

// --- high_level ---

// VF-HL-05: with the client's config, NGN's creation completes only while the gate's rate is fresh.
// NOTE: The gate is read after the creation, at its block: the creation writes nothing the gate keeps.
rule hlVfACompletedCreationAtTheNgnPointFoundTheGateRateFresh(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);
    bytes32 id = keccak256(p.currencyName);

    createCurrency(e, p);

    assert(!_Gate.isStale(e, id), "a currency goes live only on a fresh rate");
}

// VF-HL-05a: with the client's config, NGN's creation completes only once its proof request is bound.
rule hlVfACompletedCreationAtTheNgnPointFoundItsProofRequestBound(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);
    bytes32 id = keccak256(p.currencyName);

    createCurrency(e, p);

    assert(_Gate.isBound(e, id), "a currency goes live only once its proof request is bound");
}

// --- reachability ---

// VF-RC-05: with the client's config, NGN's creation can pass the gate's own checks and complete.
// NOTE: The example's start is not real: it is 1970, the proof verifier has no code and the first pool opens at price
// 0. The claim needs none of it.
rule rcVfCreateCurrencyCanReturnAtTheNgnPointWithTheGatesOwnChecks(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    satisfy(true, "the admission runs through to its registration");
}
