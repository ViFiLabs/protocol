// While a request can still pay, it shows pending shares until its epoch is fully funded. Own file: by topic only.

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

// VU-UT-17: while a request can still pay, it shows pending shares until its epoch is fully funded.
rule utVuAPayableRequestPendsUntilItsEpochIsFullyFunded(env e, uint64 ep, address c) {
    setupVifiUSDCValidState(e);

    bool priced = ep != 0 && ghostVuEpochFulfilled[ep];
    uint256 remaining = require_uint256(ghostVuRequested256[ep][c] - ghostVuClaimed256[ep][c]);
    bool payable = remaining != 0 && settlementAssetsExt(e, ep, remaining) != 0;

    uint256 pending = pendingRedeemRequest(e, ep, c);

    assert(priced && payable && pending == 0 => ghostVuEpochPaid256[ep] == ghostVuEpochObligation256[ep],
        "no payable request reads zero pending while its epoch is still short");
}
