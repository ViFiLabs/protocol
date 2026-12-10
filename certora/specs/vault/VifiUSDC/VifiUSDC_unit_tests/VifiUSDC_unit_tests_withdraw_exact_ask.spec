// A withdrawal records exactly the USDC requested as paid out of its epoch. Own file: by topic only.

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

// VU-UT-20: a withdrawal records exactly the USDC requested as paid out of its epoch.
rule utVuAWithdrawalBooksExactlyTheUsdcAskedFor(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint deliveredBefore = ghostVuEpochDelivered256[ep];

    withdraw(e, assets, receiver, controller);

    assert(found => ghostVuEpochDelivered256[ep] == deliveredBefore + assets,
        "a withdrawal books exactly the USDC it asks for");
}
