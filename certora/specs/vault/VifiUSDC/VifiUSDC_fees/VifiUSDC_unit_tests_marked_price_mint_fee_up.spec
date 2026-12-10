// A mint charges exactly the gross its shares cost at the marked NAV, the entry fee rounded up. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/unit/VifiUSDC_unit_tests_marked_price_mint_fee_up_definitions.spec";
import "../setup/unit/VifiUSDC_unit_tests_preview_pending_gain_definitions.spec";

// The mint price parts restated for the fixed code: the charge as the fixed _grossForShares rounds it, the entry fee
// rounded up, and the quote's NAV read from the one venue the previews' scene lists.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SAFE: the core's termination gate, a free answer from the previews' own ghost (MetaVifi.terminationPending)
override function vuCoreTerminationPendingCVL() returns bool {
    return ghostVuPgTerminationPending;
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The core model's putFloat word for word, first noting the holders' book and the supply as the call's USDC arrives.
override function mvPutFloatCVL(env e, address core, uint256 amount) {
    if (!ghostVuMpArrived) {
        mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
        ghostVuMpBookAtArrival = MV_CVL_NAV_WAD() > senior ? MV_CVL_NAV_WAD() - senior : 0;
        ghostVuMpSupplyAtArrival = ghostERC20TotalSupply256[_VifiUSDC];
        ghostVuMpArrived = true;
    }
    if (to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256) {
        revert("ProtocolPaused");
    }
    ghostMvCvlAU256 = ghostMvCvlAU256 + amount;
    safeTransferFromERC20CVL(ghostMvCvlUsdc, core, e.msg.sender, core, amount);
}

// --- unit_tests ---

// VU-UT-41f: a mint charges exactly the gross its shares cost at the marked NAV, the entry fee rounded up.
// NOTE: The tie alone, with no premise. The book and supply are noted as the mint's USDC reaches the core; since
// the price read only the new shares moved them.
rule utVuAMintChargesTheGrossItsSharesCostAtTheMarkedNavWithTheFeeRoundedUp(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    require(!ghostVuMpArrived, "SAFE: the rule's own record of the arrival starts unset");

    mathint entry = ghostVuEntryFeeBps16;

    mathint assets = mint(e, shares, receiver);

    mathint book = ghostVuMpBookAtArrival;
    mathint supply = ghostVuMpSupplyAtArrival - shares;
    assert(ghostVuMpArrived && assets == vuMpGrossForSharesFeeUp(shares, book, supply, entry),
        "the charge is the fixed code's gross for the shares at the book noted as the mint's USDC arrives");
}
