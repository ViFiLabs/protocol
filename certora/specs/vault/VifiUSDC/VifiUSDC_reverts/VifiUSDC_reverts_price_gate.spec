// A deposit is refused once the valuation leaves holders no equity over the vault's debts and fees. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";
import "../setup/core/VifiUSDC_reverts_price_gate_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws; after the redraw, the call's first mark
// records the NAV it leaves.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
    if (ghostVifiKeeperMarkCalls == 1) {
        ghostVuNavAtFirstMark = MV_CVL_NAV_WAD();
    }
}

// VU-RV-42: a first deposit fails when the updated valuation is below the vault's debts and fees.
rule rvVuFirstDepositRefusesWhileTheMarkedNavIsShortOfTheSeniorClaims(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool noShares = ghostERC20TotalSupply256[_VifiUSDC] == 0;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * 1000000000000;

    deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(noShares && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark < senior => reverted,
        "no first deposit is priced while its mark leaves the NAV short of the senior claims");
}

// VU-RV-43: with shares live, a deposit fails when the new valuation leaves no equity over debts and fees.
rule rvVuDepositRefusesWhileTheMarkedNavLeavesTheHoldersNoEquity(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool sharesLive = ghostERC20TotalSupply256[_VifiUSDC] != 0;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * 1000000000000;

    deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(sharesLive && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark <= senior => reverted,
        "no deposit is priced while its mark leaves the holders no equity");
}
