// Entry file for the fee dust rules, the fee clock as the vault stamps it. Own file: that premise.

import "VifiUSDC_high_level_time_fee_dust.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The scene's valid-state setup word for word, then the fee clock as the constructor and _accrueTimeFees stamp
// it, so a run does not start from a stamp the vault never holds.
override function setupVifiUSDCValidState(env e) {
    setupVifiUSDC(e);
    requireVifiUSDCInvariants(e);
    require(ghostVuLastFeeAccrual64 != 0 && ghostVuLastFeeAccrual64 <= e.block.timestamp,
        "SAFE: the constructor and each accrual stamp the block time");
}

// NOTE: The rules as written, over the setup above.
use rule hlVuAFeeChangeNeverChargesAWholeUnitPastTheNav;
use rule rcVuACappedAccrualCanChargeTheCarriedDustPastTheNav;
