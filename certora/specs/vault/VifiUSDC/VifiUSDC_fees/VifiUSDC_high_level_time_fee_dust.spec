// Whether the fee dust carried after the cap can charge past the NAV, and by how much. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// --- high_level ---

// VU-HL-103: without performance fee or revaluation, a fee change never charges a unit past the NAV.
// NOTE: The dust carried in is under one raw unit and is added after the cap; the keeper's mark stays neutral.
rule hlVuAFeeChangeNeverChargesAWholeUnitPastTheNav(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(ghostVuPerfFeeBps16 == 0, "SCOPE: no performance fee; only the management fee accrues");

    mathint navBefore = liveNav(e);
    mathint chargedBefore = ghostVuPendingFees256 + ghostMvCvlTU256;

    setFees(e, entry, exit, mgmt, perf);

    mathint rise = (ghostVuPendingFees256 + ghostMvCvlTU256 - chargedBefore) * USDC_TO_WAD_VU_CVL();
    assert(rise < navBefore + USDC_TO_WAD_VU_CVL(), "the charge never passes the NAV by a whole raw unit");
}

// --- reachability ---

// VU-RC-53: at the cap, carried dust can take a fee change's charge just past the NAV.
// NOTE: At the top rate the cap binds after 50 years, which the stamped fee clock allows; the mark stays neutral.
rule rcVuACappedAccrualCanChargeTheCarriedDustPastTheNav(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf)
{
    setupVifiUSDCValidState(e);
    require(ghostVuPerfFeeBps16 == 0, "SCOPE: no performance fee; only the management fee accrues");

    mathint navBefore = liveNav(e);
    mathint chargedBefore = ghostVuPendingFees256 + ghostMvCvlTU256;
    mathint billedBefore = chargedBefore * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;

    setFees(e, entry, exit, mgmt, perf);

    mathint charged = ghostVuPendingFees256 + ghostMvCvlTU256;
    mathint billed = charged * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;
    mathint rise = (charged - chargedBefore) * USDC_TO_WAD_VU_CVL();
    satisfy(billed - billedBefore == navBefore && rise > navBefore && rise < navBefore + USDC_TO_WAD_VU_CVL(),
        "a capped charge can pass the NAV by under one raw unit");
}
