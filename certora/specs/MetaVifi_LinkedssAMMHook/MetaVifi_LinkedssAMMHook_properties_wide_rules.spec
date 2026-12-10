// Only swaps and rent claims move rent; a Guarantor call keeps others' shares and can complete beside them. Own file: its own definitions.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_wide_rules_definitions.spec";

// --- high_level ---

// MS-HL-42: only the core's swaps and its rent claim move the Beta book, the rent index or a Guarantor's rent.
// NOTE: The locked row counts only at the three exit doors: a sweep zeroes its shares and with them its earned rent,
// which no one can claim (the hook's sweep); the conf cuts the two swaps, the doors that earn the rent.
rule hlMsOnlyTheSwapsAndARentClaimMoveTheGuarantorsRent(env e, method f, calldataarg args, address h)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(h != 0 || MS_REQUEST(f) || MS_PAYOUT(f) || MS_BOOK_CLOSURE(f),
        "SCOPE: a Guarantor's rent, and the locked row's at the three exit doors, as MS-HL-22 to 24 hold it");

    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint indexBefore = ghostMvOneRentPerShare256;
    mathint owedBefore = msClaimableRentWad(h);

    f(e, args);
    mathint betaAfter = ghostMvOneCurrencyBU256;
    mathint indexAfter = ghostMvOneRentPerShare256;
    mathint owedAfter = msClaimableRentWad(h);

    assert(betaAfter != betaBefore || indexAfter != indexBefore || owedAfter != owedBefore
        => MS_SWAP_DOOR(f) || MS_RENT_CLAIM(f),
        "the Guarantors' rent is earned at a swap and paid at a claim, and no other door moves it");
}

// MS-RC-22: a Guarantor external function on the core can complete while a Guarantor has rent to claim.
rule rcMsAGuarantorDoorCanCompleteWhileAGuarantorHasRentToClaim(env e, uint8 door, bytes32 id, address owner,
    uint256 a, uint256 b, uint256 c, address h)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(h != 0, "SCOPE: a Guarantor's rent");

    mathint owedBefore = msClaimableRentWad(h);

    msCallAGuarantorDoor(e, door, id, owner, a, b, c);

    satisfy(owedBefore > 0, "a deposit, request, payout or closure goes through over a Guarantor's unpaid rent");
}

// MS-HL-43: no Guarantor external function on the core moves another holder's shares, active or pending.
// NOTE: The four functions: a deposit, a withdrawal request, a payout and a book closure, each for the owner it names.
rule hlMsAGuarantorDoorMovesNoOtherHoldersShares(env e, uint8 door, bytes32 id, address owner, uint256 a,
    uint256 b, uint256 c, address other)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(other != owner, "SCOPE: a holder other than the owner the door is called for");
    require(door == 0 => other != 0, "SCOPE: at a deposit another Guarantor; MS-HL-01 holds the locked row");

    mathint activeBefore = ghostSsShares256[other];
    mathint pendingBefore = ghostSsPendingShares256[other];

    msCallAGuarantorDoor(e, door, id, owner, a, b, c);
    mathint activeAfter = ghostSsShares256[other];
    mathint pendingAfter = ghostSsPendingShares256[other];

    assert(activeAfter == activeBefore && pendingAfter == pendingBefore,
        "a Guarantor door moves only the shares of the owner the core was called for");
}

// MS-RC-23: a Guarantor external function on the core can complete while another holder holds shares.
rule rcMsAGuarantorDoorCanCompleteWhileAnotherHolderHoldsShares(env e, uint8 door, bytes32 id, address owner,
    uint256 a, uint256 b, uint256 c, address other)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(other != owner, "SCOPE: a holder other than the owner the door is called for");
    require(door == 0 => other != 0, "SCOPE: at a deposit another Guarantor; MS-HL-01 holds the locked row");

    mathint heldBefore = ghostSsShares256[other] + ghostSsPendingShares256[other];

    msCallAGuarantorDoor(e, door, id, owner, a, b, c);

    satisfy(heldBefore > 0, "a deposit, request, payout or closure goes through beside another holder's shares");
}
