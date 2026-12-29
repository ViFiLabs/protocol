// Entry file for other holders' shares at a deposit beside the Issuer's shares. Own file: that call and its start.

import "MetaVifi_LinkedssAMMHook_properties_wide_rules.spec";
import "setup/MetaVifi_LinkedssAMMHook_second_guarantor_definitions.spec";

// The scene's valid-state setup word for word, then the start of the second Guarantor's deposit.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    setupMsSecondDepositStart(e);
}

// The first of the four calls alone, with the example's figures.
override function msCallAGuarantorDoor(env e, uint8 door, bytes32 id, address owner, uint256 a, uint256 b, uint256 c) {
    require(door == 0 && id == ghostMvCurrencyIdOne && owner == ghostMsSecondGuarantor
        && to_mathint(a) == MS_SECOND_FT() && to_mathint(b) == MS_SECOND_RWA_FIAT()
        && to_mathint(c) == MS_SECOND_SHARES(),
        "SCOPE: the second Guarantor deposits 1,000,000 of each token for at least the shares they are worth");
    _MetaVifi.addLiquidity(e, id, owner, a, b, c);
}

// NOTE: The rule as written, over the two functions above; properties_wide_rules.conf takes it from any start.
use rule hlMsAGuarantorDoorMovesNoOtherHoldersShares;
// NOTE: The rule as written, over the same two functions, so it is the completed call the rule above speaks of.
use rule rcMsAGuarantorDoorCanCompleteWhileAnotherHolderHoldsShares;
