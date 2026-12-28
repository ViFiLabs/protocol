import "setup/ViFiFactory_create_currency_ngn_point_definitions.spec";

// The NGN point's refusal on a replay of createCurrency's checks, which a bridge holds to its lines: under via-IR
// createCurrency's own calls from the amplification check on carry no resolved signature; the replay's calls resolve.

// --- reverts ---

// VF-RV-05: with NGN's config, a copy of the factory's checks refuses a hook of another amplification.
// NOTE: The refusal read on the replayed checks, where the hook's own getter answers before any pool opens.
rule rvVfTheReplayedNgnChecksRefuseAHookOfAnotherAmplification(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);
    require(ghostVfNgnAmplification[p.ssammHook] != p.ssammA,
        "SCOPE: the hook answers an amplification other than the signed one");

    replayCreateCurrencyChecks@withrevert(e, p);

    assert(lastReverted, "a creation on a hook of another amplification never completes");
}

// --- reachability ---

// VF-RC-02a: with NGN's config, a copy of the factory's checks can pass.
// NOTE: The example's start is not real: it is 1970 and a 1 wei rate was accepted at time 0. The code cannot hold it.
rule rcVfTheReplayedNgnChecksCanPass(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    replayCreateCurrencyChecks(e, p);

    satisfy(true, "the admission passes the door's checks");
}
