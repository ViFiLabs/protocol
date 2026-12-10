// Whether a management fee accrual charges at most the NAV it is charged against. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// --- unit_tests ---

// VU-UT-48: with no performance fee, a fee change's management accrual never charges more than its NAV.
// NOTE: The keeper's mark stays neutral, as in a vault with no activity, so the NAV read before the call is the one
// the fee is charged on. Checked on the fee change, with no performance fee.
rule utVuAManagementAccrualChargesAtMostTheNav(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(ghostVuPerfFeeBps16 == 0, "SCOPE: no performance fee is charged, so only the management fee accrues");

    mathint navBefore = liveNav(e);
    mathint billedBefore = (ghostVuPendingFees256 + ghostMvCvlTU256) * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;

    setFees(e, entry, exit, mgmt, perf);

    mathint billed = (ghostVuPendingFees256 + ghostMvCvlTU256) * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;
    assert(billed - billedBefore <= navBefore, "the accrual charges at most the NAV it is charged against");
}
