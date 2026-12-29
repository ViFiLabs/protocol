// Entry file for the refused leg rules, seven days after the Issuer's exit request. Own file: that start.

import "MetaVifi_LinkedssAMMHook_properties_refused_leg.spec";
import "setup/MetaVifi_LinkedssAMMHook_guarantor_examples_definitions.spec";

// The imported file's take word for word: an override binds only in the file a run file names.
override function takePoolManagerCVL(address pm, address caller, address currency, address to, uint256 amount) {
    require(to_mathint(amount) <= PM_MAX_INT128(), "ASSERT: SafeCastOverflow, the amount fits int128");
    require(currency != 0, "TRUSTED: every pool the protocol trades has two ERC20 legs, so no take pays native value");
    if (ghostMsLegRefusesTo[currency][to]) {
        revert("the token refuses the move to its receiver");
    }
    accountDeltaPoolManagerCVL(pm, caller, currency, 0 - amount);
    require(transferERC20CVL(currency, pm, to, amount), "ASSERT: the PoolManager pays a take from its own balance");
}

// The scene's valid-state setup word for word, then the start above, for some buyer of the purchase.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    address buyer;
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    setupMsPayoutExampleStart(e, ghostMvOneCurrencyIssuer, buyer);
}

// The owner both rules pay is the one whose request waits; its share of the pending total is set by the start.
override function requireMsHookPendingWithinTheTotal(address owner) {
    require(owner == ghostMvOneCurrencyIssuer, "SCOPE: the payout goes to the Issuer, whose request waits");
    require(ghostMsLegRefusesTo[ghostMvOneCurrencyRwaFiat][owner] && !ghostMsLegRefusesTo[ghostMvOneCurrencyFt][owner],
        "SCOPE: the Issuer's account is frozen in the rwaFiat and not in the FT");
}

// NOTE: The rule as written, over the setup above; properties_refused_leg.conf takes it from any start.
use rule hlMsACompletedPayoutsSlicesPaidOrHeldMeetBothMinima;
// NOTE: The rule as written, over the setup above, so it is the completed payout the rule above speaks of.
use rule rcMsAPayoutCanCompleteWithItsFiatLegHeldUnderAPositiveMinimum;
