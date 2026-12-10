// A manager fee books no more than the float left. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-31: a manager fee books no more than the float the unbooked loss and the reservation leave.
rule hlMvAManagerFeeBooksWithinTheUnreservedFloat(env e, uint256 amount) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;
    mathint unreserved = ceiling > ghostMvAResU256 ? ceiling - ghostMvAResU256 : 0;

    uint256 booked = _MetaVifi.accrueManagerFee(e, amount);

    assert(booked <= unreserved, "the fee booked stays within the unreserved float net of the loss");
}
