// A mint keeps the share price on the real call, its roundings proved apart. Own file: its own mulDiv model.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/high_level/VifiUSDC_high_level_marked_price_mint_parts_definitions.spec";
import "../setup/high_level/VifiUSDC_high_level_preview_pending_gain_definitions.spec";
import "../setup/pricing/VifiUSDC_pricing_rounding_facts_definitions.spec";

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

// PROVER: any answer, the same for the same operands and rounding, so it covers the exact quotient and divides nothing
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    return ghostVuMulDivQuotient(numerator, multiplier, denominator, roundingUp);
}

// --- high_level ---

// VU-HL-79d: after mark and time fees, a mint keeps the share price, up only by rounding.
// NOTE: The price before is the book and supply noted as the mint's USDC arrives, after the call's own mark and
// time fees; the rise is under one raw USDC unit and one wei spread over the supply after.
rule hlVuAMintKeepsTheSharePriceByItsRoundings(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    require(!ghostVuMpArrived, "SAFE: the rule's own record of the arrival starts unset");
    mathint fee = ghostVuEntryFeeBps16;

    mint(e, shares, receiver);

    mathint book = ghostVuMpBookAtArrival;
    mathint supply = ghostVuMpSupplyAtArrival - shares;
    mathint navAfter = liveNav(e);
    mathint supplyAfter = ghostERC20TotalSupply256[_VifiUSDC];
    require(vuRfTheGrossLessItsFeeIsTheNet(vuRfNetForShares(shares, book, supply), fee),
        "PROVED: hlVuAGrossLessItsFeeIsTheNetItWasMadeFrom");
    require(vuRfTheNetKeepsThePrice(shares, book, supply, navAfter, supplyAfter),
        "PROVED: hlVuASharesNetJoiningTheBookKeepsTheSharePrice");

    assert(VU_RF_PRICE_KEPT_UP_ONLY_BY_ROUNDING(book, supply, navAfter, supplyAfter),
        "the mint keeps the price, up only by rounding");
}
