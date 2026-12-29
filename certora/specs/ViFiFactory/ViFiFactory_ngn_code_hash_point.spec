// Whether NGN's admission reads its VARQ hook's code, from one start. Own file: its first rule is expected to fail.

import "setup/ViFiFactory_ngn_code_hash_point_definitions.spec";

// --- high_level ---

// VF-HL-04b: from one start, NGN's completed creation read its VARQ hook's code hash.
// UNSAFE: one fresh factory and one creation, NGN's at its genesis rate; we lose other starts
rule hlVfACompletedCreationReadTheVarqHookCodeHashFromOneStart(env e, ViFiFactory.CurrencyParams p) {
    setupVfNgnCodeHashPoint(e, p);

    createCurrency(e, p);

    assert(ghostVfPointCodeHashRead[p.varqHook], "the factory checks the code the VARQ hook runs");
}

// --- reachability ---

// VF-RC-06: NGN's creation can complete with no read of its VARQ hook's code hash.
// UNSAFE: one fresh factory and one creation, NGN's at its genesis rate; we lose other starts
rule rcVfNgnsCreationCanCompleteWithNoCodeHashRead(env e, ViFiFactory.CurrencyParams p) {
    setupVfNgnCodeHashPoint(e, p);

    createCurrency(e, p);

    satisfy(!ghostVfPointCodeHashRead[p.varqHook], "the creation returns and the VARQ hook's code hash was never read");
}
