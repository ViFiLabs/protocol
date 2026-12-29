// Entry file for the theta clock's paused time inside its open stretch. Own file: its own run.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

use invariant thetaClockPausedTimeWithinOpenStretch;
