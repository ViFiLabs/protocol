// Only a swap lets claimable rent outgrow the rent book by over a unit in one call. Own file: its own definitions.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_variable_transitions_definitions.spec";

// --- variable_transitions ---

// MS-VT-01: only a swap lets the rent Guarantors can claim outgrow the rent book by over a unit in one call.
rule vtMsNoDoorButASwapLetsClaimableRentOutgrowTheRentBook(env e, method f, address h)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) && !MS_SWAP_DOOR(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e, h);
    mathint excessBefore = MS_RENT_POTENTIAL() - MS_RENT_BOOK_SCALED();

    msRunDoorOnHolder(e, f, h);

    assert(MS_RENT_POTENTIAL() - MS_RENT_BOOK_SCALED() <= excessBefore + WAD_SS_CVL(),
        "the claimable rent outgrows the rent book by at most one wei of rent");
}
