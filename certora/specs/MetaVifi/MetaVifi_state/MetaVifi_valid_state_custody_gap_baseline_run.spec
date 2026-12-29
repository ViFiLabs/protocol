// Entry file for the custody gap rule on the baseline setup; adds no rule. Own file: the old run file stays as it is.

import "MetaVifi_valid_state_custody_gap.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

use rule custodyGapWidensOnlyByARetirementWithinTheReserve;
