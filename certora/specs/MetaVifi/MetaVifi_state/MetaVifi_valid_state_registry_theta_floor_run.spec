// Entry file for a registered currency's theta floor, the deployment's floor held. Own file: its own run.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts expansion, contraction from every property

use invariant registeredCurrencyHasThetaFloorWithFloorHeld;
