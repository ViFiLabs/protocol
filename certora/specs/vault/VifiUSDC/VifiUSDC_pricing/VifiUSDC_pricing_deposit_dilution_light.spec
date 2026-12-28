// A deposit never dilutes the staying holders, its rounding proved apart. Own file: its own mulDiv model.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/high_level/VifiUSDC_high_level_marked_price_mint_parts_definitions.spec";
import "../setup/pricing/VifiUSDC_pricing_price_kept_facts_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SCOPE: on this conf the keeper's mark books nothing, so each function prices on the NAV read before it.
override function onMarkVifiKeeperCVL(env e) {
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

// VU-HL-42a: with no time fee, no deposit lowers the share price by more than one unit.
// NOTE: With shares live, no time fee and a mark that books nothing, so the price read before is the one it strikes.
// NOTE: The book and supply are noted as the deposit's USDC arrives: the figures its shares are priced at.
rule hlVuADepositNeverDilutesTheStayingHoldersByItsRounding(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    require(!ghostVuMpArrived, "SAFE: the rule's own record of the arrival starts unset");
    mathint fee = ghostVuEntryFeeBps16;

    bool inScope = ghostERC20TotalSupply256[_VifiUSDC] != 0 && ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;
    mathint before = sharePrice(e);

    uint256 shares = deposit(e, assets, receiver);
    mathint book = ghostVuMpBookAtArrival;
    mathint supply = ghostVuMpSupplyAtArrival - shares;

    require(vuPkADepositNeverLowersThePrice(assets - vuPpEntryFee(assets, fee), book, supply),
        "PROVED: hlVuADepositsNetAndItsSharesNeverLowerTheSharePrice");

    assert(inScope => sharePrice(e) + 1 >= before, "a deposit never dilutes the holders who stay");
}
