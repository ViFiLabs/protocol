// A reservation release lowers the reservation and leaves the float. Own file: by topic only; it could join the high level files.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// --- high_level ---

// MV-HL-279: releasing a reservation lowers it by the amount released and leaves the float unchanged.
rule hlMvAReleaseLowersTheReservationByItsAmountAndKeepsTheFloat(env e, uint256 amount) {
    SETUP_MV(e, e);

    mathint reservedBefore = ghostMvAResU256;
    mathint floatBefore = ghostMvAU256;

    _MetaVifi.releaseFloat(e, amount);

    assert(reservedBefore - ghostMvAResU256 == to_mathint(amount) && ghostMvAU256 == floatBefore,
        "the released USDC stays in the core's float, no longer set aside");
}
