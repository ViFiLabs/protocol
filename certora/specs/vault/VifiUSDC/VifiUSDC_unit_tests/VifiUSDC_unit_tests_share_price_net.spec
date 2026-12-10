// The share price never counts the unpaid obligations or the pending fees. Own file: by topic only.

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

// VU-UT-15: the share price never counts the unpaid obligations or the pending fees.
rule utVuSharePriceLeavesOutTheSeniorClaims(env e) {
    setupVifiUSDCValidState(e);

    mathint booked = MV_CVL_NAV_WAD();
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint netted = booked > senior ? booked - senior : 0;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];

    mathint price = sharePrice(e);

    assert(price * (supply + 10^DECIMALS_OFFSET_VU_CVL()) <= (netted + USDC_TO_WAD_VU_CVL()) * WAD_VU_CVL(),
        "senior claims never lift the price a holder's share reads");
}
