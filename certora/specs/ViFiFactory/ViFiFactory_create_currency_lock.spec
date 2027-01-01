// createCurrency's lock ceiling, on the function and on its replayed checks. Own file: it counts amplification reads.

methods {
    // SAFE: the ssAMM hook's lock, a getter of the proxy's storage that never reverts; one ghost answers it
    function _.commitmentLock() external => ghostVfCommitmentLock expect uint64 ALL;
    // SAFE: the ssAMM hook's amplification, a getter of the proxy's storage that never reverts; each read counted
    function _.amplification() external => vfAmplificationReadCVL() expect uint64 ALL;
}

// The commitment lock the factory reads off the ssAMM hook it is handed.
persistent ghost uint64 ghostVfCommitmentLock;

// The amplification reads of a call, kept when the call reverts after them.
persistent ghost mathint ghostVfAmplificationReads;

// SAFE: retyped SSAMM_MAX_COMMITMENT_LOCK (90 days) of ssAMMHook.sol, which exposes no getter
definition MAX_COMMITMENT_LOCK_VF_CVL() returns mathint = 7776000;

// One amplification read: counted, its value free.
function vfAmplificationReadCVL() returns uint64 {
    ghostVfAmplificationReads = ghostVfAmplificationReads + 1;
    uint64 amplification;
    return amplification;
}

// A currency name of one word at most. createCurrency and its replayed checks hash the name, and past the Prover's
// hashing bound a run fails on the bound, not on the code.
function requireAOneWordCurrencyName(ViFiFactory.CurrencyParams p) {
    require(p.currencyName.length <= 32, "UNSAFE: a name of at most 32 bytes, within the hashing bound");
}

// --- reverts ---

// VF-RV-02: createCurrency refuses a hook whose commitment lock is above 90 days.
// NOTE: Read on the external function itself. The refusal comes before the hook's amplification is read.
rule rvVfCreateCurrencyRefusesALockAboveNinetyDays(env e, ViFiFactory.CurrencyParams p) {
    requireAOneWordCurrencyName(p);
    bool tooLong = ghostVfCommitmentLock > MAX_COMMITMENT_LOCK_VF_CVL();

    createCurrency@withrevert(e, p);
    bool reverted = lastReverted;

    assert(tooLong => reverted, "createCurrency refuses a lock above 90 days");
}

// VF-RV-03: a copy of the factory's checks stops locks above 90 days before reading the amplification.
// NOTE: Read on the replayed checks, which a bridge holds to the external function's lines: under via-IR only the
// replay's own amplification read resolves.
rule rvVfTheReplayedChecksStopALockAboveNinetyDaysBeforeTheAmplificationRead(env e, ViFiFactory.CurrencyParams p) {
    requireAOneWordCurrencyName(p);
    bool tooLong = ghostVfCommitmentLock > MAX_COMMITMENT_LOCK_VF_CVL();
    mathint readsBefore = ghostVfAmplificationReads;

    replayCreateCurrencyChecks@withrevert(e, p);

    assert(tooLong => ghostVfAmplificationReads == readsBefore,
        "a lock above 90 days stops before the amplification check");
}

// --- reachability ---

// VF-RC-04: a copy of the factory's checks lets a 90-day commitment lock past the lock check.
rule rcVfCreateCurrencyPassesALockOfNinetyDays(env e, ViFiFactory.CurrencyParams p) {
    requireAOneWordCurrencyName(p);
    mathint readsBefore = ghostVfAmplificationReads;

    replayCreateCurrencyChecks@withrevert(e, p);

    satisfy(ghostVfCommitmentLock == MAX_COMMITMENT_LOCK_VF_CVL() && ghostVfAmplificationReads > readsBefore,
        "a lock of 90 days passes the lock check");
}
