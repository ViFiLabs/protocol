// A call closing a priced epoch releases its undelivered remainder to the core. Own file: it watches the release.

import "VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The epoch a rule watches, and the first release the core takes once that epoch has closed.
persistent ghost uint64 ghostVuRelWatchedEpoch64;
persistent ghost bool ghostVuRelSeen;
persistent ghost mathint ghostVuRelAmount256;

// Whether an epoch is priced and all its requested shares are claimed or discharged.
definition VU_REL_EPOCH_CLOSED(uint64 ep) returns bool =
    ghostVuEpochFulfilled[ep] && ghostVuEpochClaimedShares256[ep] == ghostVuEpochSharesRequested256[ep];

// The core model's release, as written, after noting the first release taken once the watched epoch has closed.
override function mvReleaseFloatCVL(uint256 amount) {
    if (!ghostVuRelSeen && VU_REL_EPOCH_CLOSED(ghostVuRelWatchedEpoch64)) {
        ghostVuRelSeen = true;
        ghostVuRelAmount256 = amount;
    }
    if (to_mathint(amount) > ghostMvCvlAResU256) {
        revert("Vault__ReleaseExceedsReserve");
    }
    ghostMvCvlAResU256 = ghostMvCvlAResU256 - amount;
}

// --- variable_transitions ---

// VU-VT-26: a call closing a priced epoch with a remainder releases exactly that remainder to the core at once.
rule vtVuAClosingCallReleasesTheEpochsRemainderAtOnce(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool openBefore = VU_EPOCH_OPEN(ep);
    ghostVuRelWatchedEpoch64 = ep;
    ghostVuRelSeen = false;
    ghostVuRelAmount256 = 0;

    f(eFunc, args);

    mathint remainder = ghostVuEpochPaid256[ep] - ghostVuEpochDelivered256[ep];
    assert(openBefore && VU_REL_EPOCH_CLOSED(ep) && remainder > 0
        => ghostVuRelSeen && ghostVuRelAmount256 == remainder, "the closing release is the epoch's remainder");
}

// --- reachability ---

// VU-RC-57: a redemption can close a priced epoch and release a remainder above zero to the core.
rule rcVuAClosingRedeemReleasesARemainderToTheCore(env e, uint256 shares, address receiver, address controller,
    uint64 ep) {
    setupVifiUSDCValidState(e);
    require(receiver != currentContract && controller != currentContract, "SCOPE: no party is the vault itself");

    bool openBefore = VU_EPOCH_OPEN(ep);
    ghostVuRelWatchedEpoch64 = ep;
    ghostVuRelSeen = false;
    ghostVuRelAmount256 = 0;

    redeem(e, shares, receiver, controller);

    mathint remainder = ghostVuEpochPaid256[ep] - ghostVuEpochDelivered256[ep];
    satisfy(openBefore && VU_REL_EPOCH_CLOSED(ep) && remainder > 0 && ghostVuRelSeen
        && ghostVuRelAmount256 == remainder, "a closing redemption releases a remainder");
}
