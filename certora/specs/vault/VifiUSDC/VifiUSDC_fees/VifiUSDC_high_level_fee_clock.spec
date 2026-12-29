// A deposit or a mint restarts the fee clock at its own time. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/high_level/VifiUSDC_high_level_fee_clock_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-HL-68: a deposit or a mint restarts the fee clock at its own time.
rule hlVuADepositOrAMintRestartsTheFeeClock(env e, method f, calldataarg args)
filtered { f -> VU_CAPITAL_DOOR(f) } {
    setupVifiUSDCValidState(e);

    f(e, args);

    assert(to_mathint(e.block.timestamp) <= max_uint64 => ghostVuLastFeeAccrual64 == to_mathint(e.block.timestamp),
        "the last fee accrual is stamped with the call's own block time");
}
