// A loss past the vault's claim leaves the reserved float drawable. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// --- high_level ---

// MV-HL-58: with the libraries as written, a loss past the vault's claim leaves the reserved float drawable.
rule hlMvALossPastTheVaultClaimLeavesTheReservedFloatDrawable(env e) {
    setupMetaVifiValidState(e);

    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    assert(residual > vaultClaim => drawCeiling >= ghostMvAResU256,
        "the draw ceiling still covers every reserved dollar");
}
