// The withdraw limit never exceeds what a claim accepts. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// ERC4626-22: while a request can pay, the withdrawal limit never passes what the next withdrawal accepts.
// "MUST NOT be higher than the actual maximum that would be accepted (it should underestimate if necessary)."
rule maxWithdrawNeverPassesWhatTheClaimAccepts(env e, address controller) {
    setupVifiUSDCValidState(e);

    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint available = claimableExt(e, ep, controller);

    mathint limit = maxWithdraw(e, controller);

    assert(found => limit * ghostVuEpochSharesRequested256[ep] <= available * ghostVuEpochObligation256[ep],
        "the reported limit fits within what the claim takes");
}
