// Entry file for the mark calls' revert rules; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "MetaVifi_reverts_mark_termination.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

use rule rvMvMarkYieldRefusesACallerOtherThanTheKeeper;
use rule rvMvRealizeForLossRefusesACallerOtherThanTheKeeper;
use rule rvMvDeclareTerminationRefusesACallerOtherThanTheKeeper;
use rule rvMvEnforceTerminationRefusesACallerOtherThanTheKeeper;
use rule rvMvEnforceTerminationRefusesWhilePaused;
use rule rvMvDeclareTerminationRefusesATerminatedCurrency;
use rule rvMvEnforceTerminationRefusesATerminatedCurrency;
use rule rvMvDeclareTerminationRefusesAnUncosignedCurrency;
use rule rvMvMarkYieldRefusesInsideACoreDoor;
use rule rvMvRealizeForLossRefusesInsideACoreDoor;
use rule rvMvDeclareTerminationRefusesInsideACoreDoor;
use rule rvMvEnforceTerminationRefusesInsideACoreDoor;
