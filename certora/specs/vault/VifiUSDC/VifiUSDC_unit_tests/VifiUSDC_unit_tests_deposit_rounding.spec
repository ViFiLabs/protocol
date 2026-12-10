// A deposit never mints more shares than its net assets buy at the price it mints at. Own file: by topic only.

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

// VU-UT-23: a deposit never mints more shares than its net assets buy at the price it mints at.
rule utVuADepositNeverMintsMoreThanItsNetAssetsBuy(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    mathint netWad = (assets - assets * ghostVuEntryFeeBps16 / BPS_VU_CVL()) * USDC_TO_WAD_VU_CVL();

    mathint shares = deposit(e, assets, receiver);

    mathint navAfter = liveNav(e);
    mathint supplyAfter = ghostERC20TotalSupply256[_VifiUSDC];

    assert(shares * (navAfter - netWad + USDC_TO_WAD_VU_CVL())
        <= netWad * (supplyAfter - shares + 10^DECIMALS_OFFSET_VU_CVL()),
        "the shares minted never pass what the net USDC buys");
}
