// A withdrawal discharges at least the shares its USDC is worth at its epoch's rate. Own file: by topic only.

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

// VU-UT-19: a withdrawal discharges at least the shares its USDC is worth at its epoch's rate.
rule utVuAWithdrawalDischargesAtLeastTheSharesItsUsdcIsWorth(env e, uint256 assets, address receiver,
    address controller) {
    setupVifiUSDCValidState(e);

    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint obligation = ghostVuEpochObligation256[ep];
    mathint batch = ghostVuEpochSharesRequested256[ep];

    mathint shares = withdraw(e, assets, receiver, controller);

    assert(found => shares * obligation >= assets * batch,
        "the claimant gives up every share its withdrawn USDC is worth");
}
