// Entry file for the escrow and rent rules with the cut part, at the mark calls; adds no rule.

import "MetaVifi_variable_transitions_raise_cut.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

use rule vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim;
use rule vtMvRentWithItsCutFallsOnlyByARentClaim;
use rule vtMvClosedEscrowWithItsCutFallsAtMostByTheBurnedValue;
