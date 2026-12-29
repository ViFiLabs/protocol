// Depositing a mint's cost on the real calls, their roundings proved apart. Own file: its own mulDiv model.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_two_run_definitions.spec";
import "../setup/high_level/VifiUSDC_high_level_marked_price_mint_parts_definitions.spec";
import "../setup/pricing/VifiUSDC_pricing_mint_cost_facts_definitions.spec";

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

// VU-HL-46a: depositing what a mint of some shares costs gives at least those shares.
// NOTE: Both calls from one saved state, the first's persistent ghosts put back; the mark books nothing: one NAV.
// NOTE: The book and supply are noted as the mint's USDC arrives, after its time fees: the figures both price at.
rule hlVuDepositingAMintsCostGivesAtLeastItsSharesByItsRoundings(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    require(!ghostVuMpArrived, "SAFE: the rule's own record of the arrival starts unset");
    mathint fee = ghostVuEntryFeeBps16;
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 cost = mint(e, shares, receiver);
    mathint book = ghostVuMpBookAtArrival;
    mathint supply = ghostVuMpSupplyAtArrival - shares;

    putBackVuTwoRunGhostsCVL();
    uint256 got = deposit(e, cost, receiver) at init;

    require(vuRfTheGrossLessItsFeeIsTheNet(vuRfNetForShares(shares, book, supply), fee),
        "PROVED: hlVuAGrossLessItsFeeIsTheNetItWasMadeFrom");
    require(vuMcTheNetBuysTheShares(shares, book, supply), "PROVED: hlVuAMintsNetBuysAtLeastItsShares");

    assert(got >= shares, "depositing a mint's cost buys no fewer shares than the mint");
}
