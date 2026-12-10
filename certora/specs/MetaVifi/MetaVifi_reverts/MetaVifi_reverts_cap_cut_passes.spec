// A cap step an allowed caller makes within a venue's cap, gas caps kept, goes through. Own file: by topic only.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-RV-136: gas caps kept, a cap step at or under a listed venue's cap passes for a caller allowed at once.
rule rvMvACapCutAlwaysPasses(env e, address venue, uint256 newCap) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    // A newCap of max_uint256 is AYC_KEEP_EXPOSURE_CAP, which keeps the exposure cap: a call with it steps no cap
    bool cut = mvGovernanceAllows(e.msg.sender, sig:stepAdapterCap(address, uint256, uint256, uint256).selector)
        && e.msg.value == 0 && ghostMvAycListed[venue] && to_mathint(newCap) <= ghostMvAycParamsExposureCap256[venue]
        && newCap != max_uint256;

    // Both gas caps kept: AYC_KEEP_GAS_CAP is 0, so the step moves the exposure cap alone
    _MetaVifi.stepAdapterCap@withrevert(e, venue, newCap, 0, 0);
    bool reverted = lastReverted;

    assert(cut => !reverted, "a cap cut for a listed venue never fails");
}
