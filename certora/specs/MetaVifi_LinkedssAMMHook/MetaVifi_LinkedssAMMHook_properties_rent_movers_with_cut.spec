// Only the swaps and a rent claim move the rent, its written-off part counted in. Own file: a second book mirror.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_rent_with_cut_definitions.spec";

// --- high_level ---

// MS-HL-42a: only the swaps and a rent claim move the rent book, index or Guarantors' rent.
// NOTE: The rent book here is the Beta book and the rent a loss wrote off. A loss moves rent from one to the other.
// NOTE: The locked row counts only at the three exit doors: a sweep zeroes its shares and with them its earned rent,
// which no one can claim (the hook's sweep); the conf cuts the two swaps, the doors that earn the rent.
// UNSAFE: the calls that book a loss are cut, checked in the core's own scene; we lose a break inside them
rule hlMsOnlyTheSwapsAndARentClaimMoveTheRentWithItsCut(env e, method f, calldataarg args, address h)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(h != 0 || MS_REQUEST(f) || MS_PAYOUT(f) || MS_BOOK_CLOSURE(f),
        "SCOPE: a Guarantor's rent, and the locked row's at the three exit doors, as MS-HL-22 to 24 hold it");

    mathint bookBefore = MV_ONE_RENT_WITH_CUT();
    mathint indexBefore = ghostMvOneRentPerShare256;
    mathint owedBefore = msClaimableRentWad(h);

    f(e, args);
    mathint bookAfter = MV_ONE_RENT_WITH_CUT();
    mathint indexAfter = ghostMvOneRentPerShare256;
    mathint owedAfter = msClaimableRentWad(h);

    assert(bookAfter != bookBefore || indexAfter != indexBefore || owedAfter != owedBefore
        => MS_SWAP_DOOR(f) || MS_RENT_CLAIM(f),
        "the Guarantors earn at a swap and settle at a claim, and no other door changes what they are owed");
}
