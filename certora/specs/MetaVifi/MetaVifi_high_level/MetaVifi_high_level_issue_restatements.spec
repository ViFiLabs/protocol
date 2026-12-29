// The drawable reservation while a loss is unbooked. Own file: new rules only.

import "MetaVifi_high_level.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

// --- high_level ---

// MV-HL-58a: a loss past the vault's claim cuts the drawable reservation by at most itself.
rule hlMvALossPastTheVaultClaimTakesAtMostItselfFromTheReservedFloat(env e) {
    setupMetaVifiValidState(e);

    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    assert(residual > vaultClaim => drawCeiling + residual >= ghostMvAResU256,
        "the draw ceiling and the unbooked loss together still cover every reserved dollar");
}
