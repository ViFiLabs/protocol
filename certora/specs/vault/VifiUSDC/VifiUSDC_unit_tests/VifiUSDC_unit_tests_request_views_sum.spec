// While a request can still pay, its pending and claimable views and its claims add up to its shares. Own file: by topic only.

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

// VU-UT-18: while a request can still pay, its pending and claimable views and its claims add up to its shares.
rule utVuTheRequestViewsAddUpToTheRequest(env e, uint64 ep, address c) {
    setupVifiUSDCValidState(e);

    bool priced = ep != 0 && ghostVuEpochFulfilled[ep];
    uint256 remaining = require_uint256(ghostVuRequested256[ep][c] - ghostVuClaimed256[ep][c]);
    bool payable = remaining != 0 && settlementAssetsExt(e, ep, remaining) != 0;

    mathint pending = pendingRedeemRequest(e, ep, c);
    mathint claimable = claimableRedeemRequest(e, ep, c);

    assert(priced && payable => pending + claimable + ghostVuClaimed256[ep][c] == ghostVuRequested256[ep][c],
        "a payable request's views and claims add up to the shares it asked");
}
