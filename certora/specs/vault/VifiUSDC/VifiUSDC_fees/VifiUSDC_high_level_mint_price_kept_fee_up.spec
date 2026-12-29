// A mint charges its exact gross and so keeps the share price, up only by rounding. Own file: a light probe.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/high_level/VifiUSDC_high_level_marked_price_mint_fee_up_definitions.spec";
import "../setup/high_level/VifiUSDC_high_level_preview_pending_gain_definitions.spec";

// The mint door on the fixed code, in the marked-price mint scene: the exact charge, and from it the
// share price the mint leaves, measured against the book and supply noted as its USDC arrives.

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
    ghostMvCvlAU256 = ghostMvCvlAU256 + amount;
    safeTransferFromERC20CVL(ghostMvCvlUsdc, core, e.msg.sender, core, amount);
}

// --- high_level ---

// VU-HL-79b: a mint charges exactly its shares' gross at the marked NAV, entry fee rounded up.
// NOTE: The book and supply are noted as the mint's USDC arrives, after the call's own mark and time fees.
rule hlVuAMintChargesItsGrossAtTheBookNotedOnArrival(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    require(!ghostVuMpArrived, "SAFE: the rule's own record of the arrival starts unset");

    mathint entry = ghostVuEntryFeeBps16;

    mathint assets = mint(e, shares, receiver);

    mathint book = ghostVuMpBookAtArrival;
    mathint supply = ghostVuMpSupplyAtArrival - shares;
    assert(ghostVuMpArrived && assets == vuMpGrossForSharesFeeUp(shares, book, supply, entry),
        "the charge is the gross at the book noted on arrival");
}

// VU-HL-79c: after mark and time fees, a mint keeps the share price, up only by rounding.
// NOTE: The price before is the book and supply noted as the mint's USDC arrives, after the call's own mark and
// time fees; the rise is under one raw USDC unit and one wei spread over the supply after.
rule hlVuAMintKeepsTheSharePriceUpOnlyByRounding(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    require(!ghostVuMpArrived, "SAFE: the rule's own record of the arrival starts unset");

    mint(e, shares, receiver);

    mathint book = ghostVuMpBookAtArrival;
    mathint supply = ghostVuMpSupplyAtArrival - shares;
    mathint w = USDC_TO_WAD_VU_CVL();
    mathint s0 = supply + 10^DECIMALS_OFFSET_VU_CVL();
    mathint navSide = (liveNav(e) + w) * s0;
    mathint kept = (book + w) * (ghostERC20TotalSupply256[_VifiUSDC] + 10^DECIMALS_OFFSET_VU_CVL());
    assert(navSide >= kept && navSide < kept + (w + 1) * s0, "the mint keeps the price, up only by rounding");
}
