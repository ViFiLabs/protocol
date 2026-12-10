// After a fee change that moves a time fee rate, its zeroed twin can go through. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_two_run_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- reachability ---

// VU-RC-28: after a fee change that moves the management or performance rate, its zeroed twin can go through.
// NOTE: The zeroed change's two runs, at a first change of a rate the second change's fee accrual reads first.
rule rcVuAFeeChangeThatMovesARateLeavesTheZeroedChangeAPath(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf, bool zeroEntry, bool zeroExit, bool zeroMgmt, bool zeroPerf)
{
    setupVifiUSDCValidState(e);
    uint16 entryNow;
    uint16 exitNow;
    uint16 mgmtNow;
    uint16 perfNow;
    entryNow, exitNow, mgmtNow, perfNow = fees(e);
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;
    uint16 zero = 0;

    setFees(e, entry, exit, mgmt, perf);
    putBackVuTwoRunGhostsCVL();
    setFees(e, zeroEntry ? zero : entry, zeroExit ? zero : exit, zeroMgmt ? zero : mgmt,
        zeroPerf ? zero : perf) at init;

    satisfy(mgmt != mgmtNow || perf != perfNow,
        "a change that moves a rate the next change reads leaves its zeroed twin a path that returns");
}
