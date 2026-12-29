// Entry file for other holders' shares at a payout beside the Issuer's shares. Own file: that call and its start.

import "MetaVifi_LinkedssAMMHook_properties_wide_rules.spec";
import "setup/MetaVifi_LinkedssAMMHook_second_guarantor_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_pending_shares_view_definitions.spec";

// The scene's valid-state setup word for word, then the start of the second Guarantor's payout.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    setupMsSecondPayoutStart(e);
}

// The third of the four calls alone, with the example's figures.
override function msCallAGuarantorDoor(env e, uint8 door, bytes32 id, address owner, uint256 a, uint256 b, uint256 c) {
    require(door == 2 && id == ghostMvCurrencyIdOne && owner == ghostMsSecondGuarantor
        && to_mathint(a) == MS_SECOND_SLICE_FT() && to_mathint(b) == MS_SECOND_SLICE_RWA_FIAT(),
        "SCOPE: the second Guarantor takes its payout, for no less than its whole slice");
    _MetaVifi.removeLiquidity(e, id, owner, a, b);
}

// NOTE: The rule as written, over the two functions above; properties_wide_rules.conf takes it from any start.
use rule hlMsAGuarantorDoorMovesNoOtherHoldersShares;
// NOTE: The rule as written, over the same two functions, so it is the completed call the rule above speaks of.
use rule rcMsAGuarantorDoorCanCompleteWhileAnotherHolderHoldsShares;
