// When a fee change is refused under the depth fee floor. Own file: the floor's definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/pricing/VifiUSDC_depth_fee_floor_answers_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-RV-60: a fee change is refused when its entry plus exit fee is under the depth fee floor.
rule rvVuSetFeesRefusesEntryPlusExitUnderTheDepthFeeFloor(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf)
{
    setupVifiUSDCValidState(e);

    bool underFloor = entry + exit < VU_DF_FEE_FLOOR_BPS();

    setFees@withrevert(e, entry, exit, mgmt, perf);
    bool reverted = lastReverted;

    assert(underFloor => reverted, "entry plus exit below fifty bps always reverts");
}

// VU-RV-61: a fee change that sets all four rates to zero is refused.
rule rvVuSetFeesRefusesAllFourRatesAtZero(env e) {
    setupVifiUSDCValidState(e);
    uint16 zero = 0;

    setFees@withrevert(e, zero, zero, zero, zero);

    assert(lastReverted, "zero entry and exit fees fail the depth floor");
}
