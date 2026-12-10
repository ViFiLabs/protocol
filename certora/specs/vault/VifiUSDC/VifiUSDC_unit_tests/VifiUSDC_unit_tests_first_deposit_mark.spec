// A deposit into a vault with no shares leaves the share price at or under the high water mark. Own file: by topic only.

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

// VU-UT-11: a deposit into a vault with no shares leaves the share price at or under the high water mark.
rule utVuAFirstDepositLeavesTheSharePriceAtMostTheMark(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool empty = ghostERC20TotalSupply256[_VifiUSDC] == 0;

    deposit(e, assets, receiver);

    mathint price = sharePrice(e);

    assert(empty => price <= ghostVuHighWaterMark256, "a first deposit leaves the share price at or under the mark");
}
