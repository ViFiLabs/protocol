// A deposit, mint or epoch pricing updates the valuation before it changes any fee, share or price. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/unit/VifiUSDC_unit_tests_mark_first_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws; at the call's first mark it also notes what
// the vault had charged, minted, burned and struck by then.
override function onMarkVifiKeeperCVL(env e) {
    if (ghostVuMfMarksSeen == 0) {
        ghostVuMfFeeClockAtMark = ghostVuLastFeeAccrual64;
        ghostVuMfFeesAtMark = ghostVuPendingFees256;
        ghostVuMfFeeDustAtMark = ghostVuFeeDustWad256;
        ghostVuMfHighWaterMarkAtMark = ghostVuHighWaterMark256;
        ghostVuMfSupplyAtMark = ghostERC20TotalSupply256[_VifiUSDC];
        ghostVuMfOwedAtMark = ghostVuOutstandingObligation256;
    }
    ghostVuMfMarksSeen = ghostVuMfMarksSeen + 1;
    mvMarkYieldEffectCVL();
}

// --- unit_tests ---

// VU-UT-39: a deposit, mint or epoch pricing updates the valuation before it changes any fee, share or price.
rule utVuAPricingDoorMarksTheYieldBeforeItChargesOrPrices(env e, method f, calldataarg args)
filtered { f -> VU_MF_PRICING_DOOR(f) } {
    setupVifiUSDCValidState(e);
    require(ghostVuMfMarksSeen == 0, "SAFE: the rule's own count of the keeper's marks, started at zero");

    mathint clockBefore = ghostVuLastFeeAccrual64;
    mathint feesBefore = ghostVuPendingFees256;
    mathint dustBefore = ghostVuFeeDustWad256;
    mathint markBefore = ghostVuHighWaterMark256;
    mathint supplyBefore = ghostERC20TotalSupply256[_VifiUSDC];
    mathint owedBefore = ghostVuOutstandingObligation256;

    f(e, args);

    assert(ghostVuMfMarksSeen > 0 && ghostVuMfFeeClockAtMark == clockBefore && ghostVuMfFeesAtMark == feesBefore
        && ghostVuMfFeeDustAtMark == dustBefore && ghostVuMfHighWaterMarkAtMark == markBefore
        && ghostVuMfSupplyAtMark == supplyBefore && ghostVuMfOwedAtMark == owedBefore,
        "the first mark comes before any fee is queued, any share minted or burned and any price struck");
}
