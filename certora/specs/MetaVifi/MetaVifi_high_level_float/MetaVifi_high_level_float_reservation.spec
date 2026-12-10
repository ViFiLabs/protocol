// A reservation takes no more than the float left. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-32: a reservation takes no more than the float the unbooked loss and earlier reservations leave.
rule hlMvAReservationTakesWithinTheUnreservedFloat(env e, uint256 asked) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;
    mathint unreserved = ceiling > ghostMvAResU256 ? ceiling - ghostMvAResU256 : 0;

    uint256 reserved = _MetaVifi.reserveFloat(e, asked);

    assert(reserved <= unreserved, "what is reserved stays within the unreserved float net of the loss");
}
