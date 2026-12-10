// A deposit or mint adds exactly its USDC less the fee rounded up to the holders' NAV it prices at. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/unit/VifiUSDC_unit_tests_new_money_definitions.spec";
import "../setup/pricing/VifiUSDC_fees_rounded_up_definitions.spec";

// A deposit's or a mint's new money restated for the fixed code: the net that joins the holders' NAV is the USDC less
// the entry fee rounded up.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The core model's putFloat word for word, first noting the holders' book and the amount as the call's USDC arrives.
override function mvPutFloatCVL(env e, address core, uint256 amount) {
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    ghostVuNmBookAtArrival = MV_CVL_NAV_WAD() > senior ? MV_CVL_NAV_WAD() - senior : 0;
    ghostVuNmAmount = amount;
    ghostVuNmArrived = true;
    if (to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256) {
        revert("ProtocolPaused");
    }
    ghostMvCvlAU256 = ghostMvCvlAU256 + amount;
    safeTransferFromERC20CVL(ghostMvCvlUsdc, core, e.msg.sender, core, amount);
}

// --- unit_tests ---

// VU-UT-43a: a deposit or mint adds exactly its USDC less the fee rounded up to the holders' NAV it prices at.
rule utVuACapitalDoorRaisesTheHoldersNavByExactlyItsNetWithTheFeeRoundedUp(env e, method f, calldataarg args)
filtered { f -> VU_NM_CAPITAL_DOOR(f) } {
    setupVifiUSDCValidState(e);
    require(!ghostVuNmArrived, "SAFE: the rule's own record of the arrival starts unset");

    mathint entry = ghostVuEntryFeeBps16;

    f(e, args);

    mathint net = ghostVuNmAmount - VU_ENTRY_FEE_ROUNDED_UP(ghostVuNmAmount, entry);
    assert(ghostVuNmArrived && to_mathint(liveNav(e)) == ghostVuNmBookAtArrival + net * USDC_TO_WAD_VU_CVL(),
        "the whole net joins the holders' equity, none of it paying the unpaid obligations or fees");
}
