// Switching the performance fee on with shares outstanding marks the yield in that call. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- high_level ---

// VU-HL-85: switching the performance fee on with shares outstanding marks the yield in the same call.
rule hlVuSwitchingThePerformanceFeeOnMarksFirst(env e, uint16 entryBps, uint16 exitBps, uint16 mgmtBps,
    uint16 perfBps)
{
    setupVifiUSDCValidState(e);

    bool switchOn = ghostVuPerfFeeBps16 == 0 && perfBps != 0 && ghostERC20TotalSupply256[_VifiUSDC] > 0;
    mathint marksBefore = ghostVifiKeeperMarkCalls;

    setFees(e, entryBps, exitBps, mgmtBps, perfBps);

    assert(switchOn => ghostVifiKeeperMarkCalls > marksBefore,
        "switching the performance fee on marks the yield first");
}
