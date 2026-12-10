// A registered currency's theta floor, the deployment's floor held. Own file: the valid state's file is in 213 confs.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-VS-18a: a registered currency carries a nonzero theta floor, the deployment's positive floor held.
invariant registeredCurrencyHasThetaFloorWithFloorHeld(env e)
    ghostMvOneCurrencyFt != 0 => ghostMvOneThetaMinOf256 != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant thetaFloorIsPositive();
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
    }
}
