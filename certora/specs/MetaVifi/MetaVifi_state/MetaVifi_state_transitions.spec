// A terminated currency stays terminated, and other one-way states. Own file: its run files add each setup.

import "MetaVifi_valid_state.spec";

// MV-ST-01: a terminated currency stays terminated.
// UNSAFE: checked with one registered currency, swaps and registration left out; we lose a second one and those calls
rule stMvTerminationIsFinal(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;

    f(e, args);

    assert(terminatedBefore => ghostMvOneCurrencyTerminated, "a terminated currency never reopens");
}

// MV-ST-01a: a terminated currency keeps the claim rate it locked.
// UNSAFE: checked with one registered currency, swaps and registration left out; we lose a second one and those calls
rule stMvTheLockedClaimRateIsWrittenOnce(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint lockedRateBefore = ghostMvOneCurrencyLockedD256;

    f(e, args);

    assert(terminatedBefore => ghostMvOneCurrencyLockedD256 == lockedRateBefore,
        "the locked claim rate is written once");
}

// MV-ST-02: once spent, the one-time listing exemption is never restored.
// UNSAFE: swaps, registration, the mark, the write-down, the raise and termination are cut; we lose a break in them
rule stMvListingExemptionStaysSpent(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool spentBefore = ghostMvAycExemptionSpent;

    f(e, args);

    assert(spentBefore => ghostMvAycExemptionSpent, "a spent listing exemption stays spent");
}
