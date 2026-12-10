// Once holders have no equity over debts and fees, no call sells shares, yet an epoch can still be priced. Own file: by topic only.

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

// --- access_control ---

// VU-AC-15: after a valuation update leaves an empty vault short of its debts and fees, no call sells it shares.
rule acVuAShortValuationSellsAnEmptyVaultNoShares(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    bool noShares = ghostERC20TotalSupply256[_VifiUSDC] == 0;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * 1000000000000;

    f(e, args);

    assert(noShares && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark < senior
        => ghostERC20TotalSupply256[_VifiUSDC] == 0, "a short marked NAV sells an empty vault no shares");
}

// VU-AC-16: after a valuation update leaves holders no equity over debts and fees, no call sells more shares.
rule acVuAValuationLeavingNoEquitySellsNoMoreShares(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    mathint supplyBefore = ghostERC20TotalSupply256[_VifiUSDC];
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * 1000000000000;

    f(e, args);

    assert(supplyBefore != 0 && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark <= senior
        => ghostERC20TotalSupply256[_VifiUSDC] <= supplyBefore, "a marked NAV with no equity sells no more shares");
}

// --- reachability ---

// VU-RC-39: with no shares and a valuation short of debts and fees, an epoch can still be priced.
rule rcVuWithNoSharesAShortValuationStillLetsAnEpochBePriced(env e) {
    setupVifiUSDCValidState(e);

    bool noShares = ghostERC20TotalSupply256[_VifiUSDC] == 0;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * 1000000000000;

    fulfillEpoch(e);

    satisfy(noShares && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark < senior,
        "an epoch is priced after a mark that leaves an empty vault short");
}

// VU-RC-40: with shares live and a valuation leaving holders no equity, an epoch can still be priced.
rule rcVuAValuationLeavingNoEquityStillLetsAnEpochBePriced(env e) {
    setupVifiUSDCValidState(e);

    bool sharesLive = ghostERC20TotalSupply256[_VifiUSDC] != 0;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * 1000000000000;

    fulfillEpoch(e);

    satisfy(sharesLive && ghostVifiKeeperMarkCalls >= 1 && ghostVuNavAtFirstMark <= senior,
        "an epoch is priced after a mark that leaves the holders no equity");
}
