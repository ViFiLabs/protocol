// A first sale of shares leaves the price at or under the high water mark, and a deposit can make one. Own file: by topic only.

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

// --- unit_tests ---

// VU-UT-44: a call that sells an empty vault its first shares leaves the price at or under the high water mark.
rule utVuACallSellingAnEmptyVaultItsFirstSharesLeavesThePriceAtMostTheMark(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    bool empty = ghostERC20TotalSupply256[_VifiUSDC] == 0;

    f(e, args);

    bool sold = ghostERC20TotalSupply256[_VifiUSDC] != 0;
    mathint price = sharePrice(e);

    assert(empty && sold => price <= ghostVuHighWaterMark256, "an empty vault's first shares sell at most at the mark");
}

// --- reachability ---

// VU-RC-41: a deposit can sell an empty vault its first shares.
rule rcVuADepositCanSellAnEmptyVaultItsFirstShares(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool empty = ghostERC20TotalSupply256[_VifiUSDC] == 0;

    deposit(e, assets, receiver);

    satisfy(empty && ghostERC20TotalSupply256[_VifiUSDC] != 0, "a deposit sells an empty vault its first shares");
}
