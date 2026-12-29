// Entry file for the write-down's custody gap rule; adds no rule. Own file: an override binds only in the verify spec.

import "../MetaVifi_state/MetaVifi_valid_state_custody_gap.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

use rule custodyGapAfterAWriteDownIsTheOtherVenuesUnbookedGain;
