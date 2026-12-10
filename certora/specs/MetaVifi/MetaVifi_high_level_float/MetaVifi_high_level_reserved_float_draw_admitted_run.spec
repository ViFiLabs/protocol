// Entry file for the reserved float draw rule over the core's start. Own file: that premise.

import "MetaVifi_high_level_reserved_float_draw.spec";
import "../setup/core/MetaVifi_admitted_start_definitions.spec";

// The scene's valid state word for word, then the core's start, whose listing bounds hold a listed venue's gas caps
// inside the bounds listAdapter and stepAdapterCap check, so a counterexample does not start from caps they refuse.
override function setupMetaVifiValidState(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiInvariants(e);
    requireMvAdmittedStart(e);
}

// NOTE: The rule as written, over the setup above.
use rule hlMvALossPastTheVaultClaimLeavesTheReservedFloatDrawable;
