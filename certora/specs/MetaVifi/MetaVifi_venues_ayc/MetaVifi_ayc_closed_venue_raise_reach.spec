// A cap raise called on a closed venue reaches its refusal. Own file: the core's revert scene, one reach.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reachability ---

// MV-RC-263: a cap raise on a closed venue by an allowed caller can be refused.
rule rcMvACapRaiseOnAClosedVenueIsCalledAndRefused(env e, address venue, uint256 newCap) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool allowed = mvGovernanceAllows(e.msg.sender, sig:stepAdapterCap(address, uint256, uint256, uint256).selector);
    // max_uint256 is AYC_KEEP_EXPOSURE_CAP, the word that leaves the cap as it is
    bool closedRaise = ghostMvAycListed[venue] && ghostMvAycClosed[venue]
        && newCap > ghostMvAycParamsExposureCap256[venue] && newCap != max_uint256;

    // Both gas caps kept: AYC_KEEP_GAS_CAP is 0, so the step moves the exposure cap alone
    _MetaVifi.stepAdapterCap@withrevert(e, venue, newCap, 0, 0);
    bool reverted = lastReverted;

    satisfy(allowed && e.msg.value == 0 && closedRaise && reverted,
        "an allowed cap raise on a listed, closed venue is called and refused");
}
