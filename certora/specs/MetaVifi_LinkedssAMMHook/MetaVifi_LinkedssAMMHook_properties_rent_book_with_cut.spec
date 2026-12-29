// Only a rent claim lowers the rent book, its written-off part counted in. Own file: a second book mirror.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_rent_with_cut_definitions.spec";

// --- high_level ---

// MS-HL-18a: no function but a rent claim lowers the rent book, the written-off part included.
// NOTE: The rent book is the Beta book and the written-off rent together. A loss moves rent from one to the other.
// UNSAFE: the calls that book a loss are cut, checked in the core's own scene; we lose a break inside them
rule hlMsOnlyARentClaimLowersTheRentBookWithItsCut(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint owedBefore = MV_ONE_RENT_WITH_CUT();

    f(e, args);
    mathint owedAfter = MV_ONE_RENT_WITH_CUT();

    assert(owedAfter < owedBefore => MS_RENT_CLAIM(f),
        "what the Guarantors are owed falls only when one of them claims");
}
