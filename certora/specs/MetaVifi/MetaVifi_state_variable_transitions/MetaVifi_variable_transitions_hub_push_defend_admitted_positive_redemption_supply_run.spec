// The hub push's defend rule where the currency has a redemption supply. Own file: that case, as a twin.

import "MetaVifi_variable_transitions_hub_push_defend.spec";
import "../setup/core/MetaVifi_admitted_start_definitions.spec";

// The scene's valid state word for word, then the core's start, which holds the one currency's vpAMM key as
// registration writes it, so a counterexample does not start from a key no registered currency has.
override function setupMetaVifiValidState(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiInvariants(e);
    requireMvAdmittedStart(e);
    requireInvariant defendWindowAtLeastOneDay(e);
    requireInvariant defendCapWithinCompiledMaximum(e);
}

// MV-VT-30b: with a redemption supply, a hub push never raises the Allocator's remaining defend allowance.
// NOTE: With a redemption supply the NAV values the vpAMM position and the parked books at the vpAMM price.
rule vtMvAHubPushNeverRaisesTheAllocatorsDefendAllowanceWithARedemptionSupply(env e, bytes32 id, uint256 amount) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyRt] > 0,
        "SCOPE: the currency has a redemption supply, so the NAV values its pool and parked books at the price");
    mathint before = mvDefendAllowance(e);

    _MetaVifi.pushToHub(e, id, amount);

    assert(mvDefendAllowance(e) <= before, "a push leaves the Allocator no more to defend with in its window");
}

// NOTE: The reach as written, over the setup above, with the redemption supply left open.
use rule rcMvAHubPushCanRaiseTheAllocatorsDefendAllowance;
