// Entry file for six mark transitions at two external functions a Timeout left open. Own file: two run files use it.

import "../MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// UNSAFE: conf cuts addLiquidity from every property

// Every other external function read Verified in mark_termination_variable_transitions.conf, so a row fills only
// function by function: those shipped legs plus both twins here, never one twin alone.
// SCOPE: each conf runs these rules at one external function by its "method" key, markYield or realizeForLoss
use rule vtMvTerminatedEscrowNeverRises;
use rule vtMvTerminatedEscrowFallsAtMostByTheBurnedValue;
use rule vtMvReservationMovesOnlyThroughItsVaultCalls;
use rule vtMvManagerPurseMovesOnlyThroughItsFees;
use rule vtMvRegisteredCurrencyKeepsItsTerms;
use rule vtMvRegisteredCurrencyThetaFloorMovesOnlyThroughSetThetaMin;
