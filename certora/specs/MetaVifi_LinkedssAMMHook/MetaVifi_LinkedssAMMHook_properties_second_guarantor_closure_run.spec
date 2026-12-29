// Entry file for other holders' shares at a claim on a closed currency. Own file: that call and its start.

import "MetaVifi_LinkedssAMMHook_properties_wide_rules.spec";
import "setup/MetaVifi_LinkedssAMMHook_second_guarantor_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_pending_shares_view_definitions.spec";

// The scene's valid-state setup word for word, then the start of the second Guarantor's claim.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    setupMsSecondClosureStart(e);
}

// The last of the four calls alone, for the second Guarantor.
override function msCallAGuarantorDoor(env e, uint8 door, bytes32 id, address owner, uint256 a, uint256 b, uint256 c) {
    require(door == 3 && id == ghostMvCurrencyIdOne && owner == ghostMsSecondGuarantor,
        "SCOPE: the second Guarantor claims its slice of the closed currency's pool");
    _MetaVifi.claimBook(e, id, owner);
}

// NOTE: The rule as written, over the two functions above; properties_wide_rules.conf takes it from any start.
use rule hlMsAGuarantorDoorMovesNoOtherHoldersShares;
// NOTE: The rule as written, over the same two functions, so it is the completed call the rule above speaks of.
use rule rcMsAGuarantorDoorCanCompleteWhileAnotherHolderHoldsShares;
