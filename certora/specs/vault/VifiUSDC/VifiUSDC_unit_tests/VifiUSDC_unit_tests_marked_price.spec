// A deposit mints at least the whole share units its net assets buy at the price it mints at. Own file: by topic only.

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

// VU-UT-40: a deposit mints at least the whole share units its net assets buy at the price it mints at.
rule utVuADepositMintsAtLeastTheWholeUnitsItsNetAssetsBuy(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    mathint netWad = (assets - assets * ghostVuEntryFeeBps16 / BPS_VU_CVL()) * USDC_TO_WAD_VU_CVL();

    mathint shares = deposit(e, assets, receiver);

    mathint navAfter = liveNav(e);
    mathint supplyAfter = ghostERC20TotalSupply256[_VifiUSDC];

    assert((shares + 1) * (navAfter - netWad + USDC_TO_WAD_VU_CVL())
        > netWad * (supplyAfter - shares + 10^DECIMALS_OFFSET_VU_CVL()),
        "one share unit more would pass what the net USDC buys");
}

