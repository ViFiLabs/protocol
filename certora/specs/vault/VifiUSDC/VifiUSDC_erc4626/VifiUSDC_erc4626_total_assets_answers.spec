// The total assets view always answers. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_senior_claims_width.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// ERC4626-15: outside a call into the protocol, reading the vault's total assets never fails.
// "MUST NOT revert."
// NOTE: Core views read as answering outside core calls and within model widths.
rule totalAssetsNeverReverts(env e) {
    setupVifiUSDCValidState(e);
    require(VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD(),
        "UNSAFE: the unpaid obligations plus pending fees, widened to WAD, fit 256 bits");

    totalAssets@withrevert(e);

    assert(!lastReverted, "the total assets are always readable");
}
