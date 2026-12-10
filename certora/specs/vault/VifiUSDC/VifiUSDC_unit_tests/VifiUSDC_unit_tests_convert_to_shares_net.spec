// The share conversion prices at the net asset value less debts and pending fees, rounded down. Own file: by topic only.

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

// VU-UT-21: the share conversion prices at the net asset value less debts and pending fees, rounded down.
rule utVuConvertToSharesPricesTheNettedNav(env e, uint256 assets) {
    setupVifiUSDCValidState(e);

    mathint booked = MV_CVL_NAV_WAD();
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint netted = booked > senior ? booked - senior : 0;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];
    mathint worth = assets * USDC_TO_WAD_VU_CVL() * (supply + 10^DECIMALS_OFFSET_VU_CVL());
    mathint unit = netted + USDC_TO_WAD_VU_CVL();

    mathint shares = convertToShares(e, assets);

    assert(shares * unit <= worth && worth < (shares + 1) * unit,
        "the share conversion prices the netted nav, rounded down");
}
