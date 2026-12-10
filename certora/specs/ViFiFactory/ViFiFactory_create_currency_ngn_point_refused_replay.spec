import "setup/ViFiFactory_create_currency_ngn_point_definitions.spec";

// The NGN point's refusal on a replay of createCurrency's checks, which a bridge holds to its lines: under via-IR
// createCurrency's own calls from the amplification check on carry no resolved signature; the replay's calls resolve.

// --- unit_tests ---

// VF-UT-04b: at the NGN point, createCurrency's checks, replayed, refuse a hook not of the signed amplification.
// NOTE: The refusal read on the replayed checks, where the hook's own getter answers before any pool opens.
rule utVfTheReplayedNgnChecksRefuseAHookOfAnotherAmplification(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);
    require(ghostVfNgnAmplification[p.ssammHook] != p.ssammA,
        "SCOPE: the hook answers an amplification other than the signed one");

    replayCreateCurrencyChecks@withrevert(e, p);

    assert(lastReverted, "a creation on a hook of another amplification never completes");
}

// --- reachability ---

// VF-RC-02a: at the NGN point, createCurrency's checks, replayed, can pass.
rule rcVfTheReplayedNgnChecksCanPass(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    replayCreateCurrencyChecks(e, p);

    satisfy(true, "the admission passes the door's checks");
}
