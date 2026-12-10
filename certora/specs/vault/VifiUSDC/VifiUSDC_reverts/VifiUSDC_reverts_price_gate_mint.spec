// A mint is refused once the valuation leaves holders no equity over the vault's debts and fees. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";
import "../setup/core/VifiUSDC_reverts_price_gate_mint_definitions.spec";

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

// VU-RV-44: a first mint fails when the updated valuation is below the vault's debts and fees.
rule rvVuFirstMintRefusesWhileTheMarkedNavIsShortOfTheSeniorClaims(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    bool noShares = ghostERC20TotalSupply256[_VifiUSDC] == 0;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * 1000000000000;

    mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(noShares && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark < senior => reverted,
        "no first mint goes through on a marked NAV below the senior claims");
}

// VU-RV-45: with shares live, a mint fails when the new valuation leaves no equity over debts and fees.
rule rvVuMintRefusesWhileTheMarkedNavLeavesTheHoldersNoEquity(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    bool sharesLive = ghostERC20TotalSupply256[_VifiUSDC] != 0;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * 1000000000000;

    mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(sharesLive && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark <= senior => reverted,
        "no mint is priced while its mark leaves the holders no equity");
}
