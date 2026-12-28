// A deposit or mint stamps the fee clock before its USDC enters the core. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/high_level/VifiUSDC_high_level_fee_before_capital_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The core model's putFloat word for word, recording the fee clock as the call's USDC reaches the core.
override function mvPutFloatCVL(env e, address core, uint256 amount) {
    ghostVuClockAtArrival64 = ghostVuLastFeeAccrual64;
    ghostVuArrived = true;
    ghostMvCvlAU256 = ghostMvCvlAU256 + amount;
    safeTransferFromERC20CVL(ghostMvCvlUsdc, core, e.msg.sender, core, amount);
}

// --- high_level ---

// VU-HL-88: a deposit or a mint stamps the fee clock before its USDC enters the protocol.
// NOTE: The billing reads the NAV right after the clock's stamp, with no call between.
rule hlVuADepositOrAMintBillsTheIntervalBeforeItsCapitalArrives(env e, method f, calldataarg args)
filtered { f -> VU_CAPITAL_DOOR(f) } {
    setupVifiUSDCValidState(e);
    require(!ghostVuArrived, "SCOPE: binds the arrival flag to this call: it starts unset");

    f(e, args);

    assert(ghostVuArrived && to_mathint(e.block.timestamp) <= max_uint64
        => ghostVuClockAtArrival64 == to_mathint(e.block.timestamp),
        "the fee clock is stamped before the call's USDC reaches the core");
}
