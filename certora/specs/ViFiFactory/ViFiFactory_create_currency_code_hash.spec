import "setup/ViFiFactory_create_currency_code_hash_definitions.spec";

// --- unit_tests ---

// VF-UT-05: a completed createCurrency at the NGN point read the VARQ hook's code hash.
rule utVfACompletedCreationAtTheNgnPointReadTheVarqHookCodeHash(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);
    require(!ghostVfCodeHashRead[p.varqHook], "SAFE: the mark starts clear, before any code hash is read");

    createCurrency(e, p);

    assert(ghostVfCodeHashRead[p.varqHook], "the factory checks the code the VARQ hook runs");
}

// VF-UT-04c: a completed createCurrency at the NGN point read the signed amplification off its ssAMM hook.
// NOTE: The amplification read as the hook answers it: the read stub stands in for the hook's own getter.
rule utVfACompletedCreationAtTheNgnPointReadTheSignedAmplification(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    assert(ghostVfNgnAmplification[p.ssammHook] == p.ssammA, "the pool's curve runs on what the Issuer signed");
}

// --- reachability ---

// VF-RC-03: createCurrency can return at the NGN point while every code hash read is recorded.
rule rcVfCreateCurrencyCanReturnAtTheNgnPointWhereCodeHashReadsAreMarked(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    satisfy(true, "the admission runs through to its registration with the hook in place");
}
