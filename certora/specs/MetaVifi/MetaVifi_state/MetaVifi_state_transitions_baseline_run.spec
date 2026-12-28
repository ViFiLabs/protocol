// Entry file for the state transition rules; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "MetaVifi_state_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts expansion, contraction from every property
use rule stMvTerminationIsFinal;
use rule stMvTheLockedClaimRateIsWrittenOnce;
use rule stMvListingExemptionStaysSpent;
