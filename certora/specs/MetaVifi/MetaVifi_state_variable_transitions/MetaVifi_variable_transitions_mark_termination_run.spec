// Entry file for the variable transition rules at the mark calls. Own file: each run verifies one entry file.

import "MetaVifi_variable_transitions.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// UNSAFE: conf cuts addLiquidity from every property
use rule vtMvTerminatedEscrowNeverRises;
use rule vtMvTerminatedRentBookNeverRises;
use rule vtMvTerminatedCurrencyIssuesNoTokens;
use rule vtMvTerminatedRedemptionSupplyAndPositionHold;
use rule vtMvReservationMovesOnlyThroughItsVaultCalls;
use rule vtMvManagerPurseMovesOnlyThroughItsFees;
use rule vtMvRegisteredCurrencyKeepsItsTerms;
use rule vtMvRegisteredCurrencyThetaFloorMovesOnlyThroughSetThetaMin;
use rule vtMvTerminatedEscrowFallsAtMostByTheBurnedValue;
