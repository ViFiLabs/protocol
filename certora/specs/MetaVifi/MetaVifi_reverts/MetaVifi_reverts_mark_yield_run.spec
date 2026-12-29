// Entry file for the yield mark's two refusals; adds no rule. Own file: it answers the raise without its code.

import "MetaVifi_reverts_mark_termination.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";
import "../setup/termination/MetaVifi_mark_termination_refusal_raise_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

use rule rvMvMarkYieldRefusesACallerOtherThanTheKeeper;
use rule rvMvMarkYieldRefusesInsideACoreDoor;
