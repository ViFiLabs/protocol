// Entry file for the venue gas cap invariants in the core's scene. Own file: the invariants' file carries no setup.

import "MetaVifi_valid_state_venue_gas_caps.spec";
import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts expansion, contraction from every property
// UNSAFE: the first registration is out of scene, as in the core's other invariants
override definition GAS_CAPS_EXCLUDED_FUNCTION_MV(method f) returns bool =
    EXCLUDED_FUNCTION_MV(f) || REGISTRATION_DOOR_MV(f);

use invariant listedVenueReadGasAtLeastFloor {
    preserved with (env eFunc) { SETUP_MV(eFunc, eFunc); }
}

use invariant listedVenueReadGasAtMostCeiling {
    preserved with (env eFunc) { SETUP_MV(eFunc, eFunc); }
}

use invariant listedVenueWriteGasAtLeastFloor {
    preserved with (env eFunc) { SETUP_MV(eFunc, eFunc); }
}

use invariant listedVenueWriteGasAtMostCeiling {
    preserved with (env eFunc) { SETUP_MV(eFunc, eFunc); }
}

use invariant unlistedVenueHasNoReadGas {
    preserved with (env eFunc) { SETUP_MV(eFunc, eFunc); }
}

use invariant unlistedVenueHasNoWriteGas {
    preserved with (env eFunc) { SETUP_MV(eFunc, eFunc); }
}
