// A float draw above what the unbooked loss leaves is refused. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-30: drawFloat refuses a draw above the float the unbooked loss leaves.
rule hlMvADrawPastTheFloatTheLossLeavesIsRefused(env e, uint256 amount) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;

    _MetaVifi.drawFloat@withrevert(e, amount);

    assert(amount > ceiling => lastReverted, "a draw past the float net of the loss is refused");
}
