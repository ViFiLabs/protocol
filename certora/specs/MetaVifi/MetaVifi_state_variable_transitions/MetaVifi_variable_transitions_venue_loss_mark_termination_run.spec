// Entry file for MV-VT-08a at the mark calls; adds no rule. Own file: the old run file stays as it is; its setup is
// repeated here, since an override binds only in the verify spec.

import "MetaVifi_variable_transitions_venue_loss_restatements.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// The conf cuts addLiquidity, as MetaVifi_variable_transitions_mark_termination_run.spec records.

use rule vtMvLiveFeeBookFallsOutsideTheMarkAtMostByTheVenueLossPastTheFloat;
