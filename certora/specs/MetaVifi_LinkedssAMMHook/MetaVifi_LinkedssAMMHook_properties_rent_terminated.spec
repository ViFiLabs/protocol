// A Guarantor of a terminated currency can still claim a positive rent payout through the core. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// Termination leaves the Guarantors' rent claimable: the claim door keeps no live gate.

// --- reachability ---

// MS-RC-13: a Guarantor of a terminated currency can still claim a positive rent payout through the protocol.
rule rcMsRentCanBeClaimedOnATerminatedCurrency(env e, bytes32 id, address holder) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    bool terminated = ghostMvOneCurrencyTerminated;

    uint256 usdcOut = _MetaVifi.claimRent(e, id, holder);

    satisfy(terminated && usdcOut > 0, "a Guarantor of a terminated currency can still be paid its rent");
}
