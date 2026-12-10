// The asset conversion never counts the unpaid obligations or the pending fees. Own file: by topic only.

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

// VU-UT-22: the asset conversion never counts the unpaid obligations or the pending fees.
rule utVuConvertToAssetsLeavesOutTheSeniorClaims(env e, uint256 shares) {
    setupVifiUSDCValidState(e);

    mathint booked = MV_CVL_NAV_WAD();
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint netted = booked > senior ? booked - senior : 0;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];

    mathint assets = convertToAssets(e, shares);

    assert(assets * USDC_TO_WAD_VU_CVL() * (supply + 10^DECIMALS_OFFSET_VU_CVL())
        <= shares * (netted + USDC_TO_WAD_VU_CVL()),
        "senior claims never inflate the assets a share converts to");
}
