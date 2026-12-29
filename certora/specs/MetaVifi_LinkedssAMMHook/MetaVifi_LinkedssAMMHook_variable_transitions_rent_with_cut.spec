// Only a swap lets claimable rent outgrow the rent book with its written-off part. Own file: a second book mirror.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_rent_with_cut_definitions.spec";

// --- variable_transitions ---

// MS-VT-01a: only a swap lets claimable rent outgrow the whole rent book by over a unit.
// NOTE: The bound is for one call; the unit is one wei of rent.
// NOTE: The whole rent book is the Beta book and the rent a loss wrote off. A loss moves rent from one to the other.
// UNSAFE: the calls that book a loss are cut, checked in the core's own scene; we lose a break inside them
rule vtMsNoDoorButASwapLetsClaimableRentOutgrowTheRentBookWithItsCut(env e, method f, address h)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) && !MS_SWAP_DOOR(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e);
    mathint excessBefore = MS_RENT_POTENTIAL() - MS_RENT_BOOK_WITH_CUT_SCALED();

    msRunDoorOnHolder(e, f, h);

    assert(MS_RENT_POTENTIAL() - MS_RENT_BOOK_WITH_CUT_SCALED() <= excessBefore + WAD_SS_CVL(),
        "each other call adds at most one wei of rent that nothing backs");
}
