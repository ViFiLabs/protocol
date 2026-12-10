// The redeem limit never exceeds what a claim accepts. Own file: by topic only.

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

// ERC4626-25: while a request can pay, the redemption limit never passes what the next redemption accepts.
// "MUST NOT be higher than the actual maximum that would be accepted (it should underestimate if necessary)."
rule maxRedeemNeverPassesWhatTheClaimAccepts(env e, address controller) {
    setupVifiUSDCValidState(e);

    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint available = claimableExt(e, ep, controller);

    mathint limit = maxRedeem(e, controller);

    assert(found => limit <= available, "the reported limit fits within what the claim takes");
}
