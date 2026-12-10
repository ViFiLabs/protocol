// A fee change bills no performance fee while the share price is at or under the high water mark. Own file: by topic only.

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

// VU-UT-12: a fee change bills no performance fee while the share price is at or under the high water mark.
// NOTE: Checked with no management fee in force.
rule utVuNoPerformanceFeeAtOrBelowTheMark(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);

    bool noManagementFee = ghostVuMgmtFeeBps16 == 0;
    bool atOrUnderTheMark = to_mathint(sharePrice(e)) <= ghostVuHighWaterMark256;
    mathint feesBefore = ghostVuPendingFees256 + ghostMvCvlTU256;

    setFees(e, entry, exit, mgmt, perf);

    assert(noManagementFee && atOrUnderTheMark => ghostVuPendingFees256 + ghostMvCvlTU256 == feesBefore,
        "no fee is billed at or under the mark with no management fee");
}
