// An epoch's price is the updated net asset value per share, rounded down. Own file: its own reserve and fee models.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/high_level/VifiUSDC_high_level_strike_price_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The core model's reserveFloat word for word, first noting the holders' book as the call's first reservation sees it.
override function mvReserveFloatCVL(uint256 ceiling) returns uint256 {
    if (!ghostVuSkReserved) {
        ghostVuSkReserved = true;
        ghostVuSkNavAtReserve = MV_CVL_NAV_WAD();
        ghostVuSkSeniorAtReserve = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
        ghostVuSkSupplyAtReserve = ghostERC20TotalSupply256[_VifiUSDC];
    }
    mathint reserved =
        to_mathint(ceiling) < MV_CVL_UNRESERVED_FLOAT() ? to_mathint(ceiling) : MV_CVL_UNRESERVED_FLOAT();
    ghostMvCvlAResU256 = ghostMvCvlAResU256 + reserved;
    return require_uint256(reserved);
}

// The core model's accrueManagerFee word for word, first noting the same book when no reservation came before it.
override function mvAccrueManagerFeeCVL(uint256 amount) returns uint256 {
    if (!ghostVuSkReserved) {
        ghostVuSkReserved = true;
        ghostVuSkNavAtReserve = MV_CVL_NAV_WAD();
        ghostVuSkSeniorAtReserve = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
        ghostVuSkSupplyAtReserve = ghostERC20TotalSupply256[_VifiUSDC];
    }
    mathint booked = to_mathint(amount) < MV_CVL_UNRESERVED_FLOAT() ? to_mathint(amount) : MV_CVL_UNRESERVED_FLOAT();
    ghostMvCvlAU256 = ghostMvCvlAU256 - booked;
    ghostMvCvlTU256 = ghostMvCvlTU256 + booked;
    return require_uint256(booked);
}

// --- high_level ---

// VU-HL-96a: an epoch's price is the updated net asset value per share, rounded down.
// NOTE: The struck book is read at the first reservation or fee booking, its senior claims less the batch's gross
// obligations; a batch that books neither leaves the book after the call as the one struck.
rule hlVuAPricingStrikesItsPriceOnTheMarkedNavWithTheExitFeeRoundedUp(env e) {
    setupVifiUSDCValidState(e);
    require(!ghostVuSkReserved, "SAFE: the rule's own record of a reservation starts unset");

    mathint ep = ghostVuSettlementEpoch64;
    mathint batch = ghostVuEpochSharesRequested256[assert_uint64(ep)];

    fulfillEpoch(e);

    mathint pE = ghostVuEpochPE256[assert_uint64(ep)];
    mathint gross = batch * pE / SHARE_PRICE_TO_USDC_VU_CVL();
    mathint raw = ghostVuSkReserved
        ? ghostVuSkNavAtReserve - ghostVuSkSeniorAtReserve + gross * USDC_TO_WAD_VU_CVL()
        : to_mathint(liveNav(e));
    mathint navStruck = raw > 0 ? raw : 0;
    mathint supplyStruck = (ghostVuSkReserved ? ghostVuSkSupplyAtReserve : ghostERC20TotalSupply256[_VifiUSDC]) + batch;
    mathint numerator = (navStruck + USDC_TO_WAD_VU_CVL()) * WAD_VU_CVL();
    mathint denominator = supplyStruck + 10^DECIMALS_OFFSET_VU_CVL();

    assert(pE * denominator <= numerator && numerator < (pE + 1) * denominator,
        "the struck price is the floor of the marked NAV per share, the burn and the obligation not yet counted");
}
