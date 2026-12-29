// Entry file for the fee change rule's management fee, the fee clock as the vault stamps it. Own file: that premise.

import "VifiUSDC_high_level_fee_change_mark.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws; it also notes where the first mark fell
// against the vault's fee clock, which the accrual moves to the block's time.
override function onMarkVifiKeeperCVL(env e) {
    if (ghostVuCcMarksSeen == 0) {
        ghostVuCcFeeClockAtFirstMark = ghostVuLastFeeAccrual64;
    }
    ghostVuCcMarksSeen = ghostVuCcMarksSeen + 1;
    mvMarkYieldEffectCVL();
}

// The scene's valid-state setup word for word, then the fee clock as the constructor and _accrueTimeFees stamp
// it, and the share supply within the modelled balances' width.
override function setupVifiUSDCValidState(env e) {
    setupVifiUSDC(e);
    requireVifiUSDCInvariants(e);
    require(ghostVuLastFeeAccrual64 != 0 && ghostVuLastFeeAccrual64 <= e.block.timestamp,
        "SAFE: VifiUSDC's constructor stamps lastFeeAccrual and _accrueTimeFees restamps it, with the block's time");
    require(ghostERC20TotalSupply256[_VifiUSDC] <= max_uint128,
        "UNSAFE: the vault's share supply fits 128 bits, as every modelled balance does");
}

// NOTE: The rule as written, over the setup above.
use rule hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark;
