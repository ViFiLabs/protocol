// Entry file for seven mark-scene variable transitions at the two doors a Timeout left open. Own file: the door twins.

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

// Every other door read Verified in mark_termination_variable_transitions.conf, so a row fills only door by door:
// those shipped legs plus both twins here, never one twin alone.
// SCOPE: each conf runs these rules at one door by its "method" key, markYield or realizeForLoss, the two left open
use rule vtMvTerminatedEscrowFallsOnlyByAFiatClaim;
use rule vtMvTerminatedEscrowFallsAtMostByTheBurnedValue;
use rule vtMvRentBookFallsOnlyByARentClaim;
use rule vtMvReservationMovesOnlyThroughItsVaultCalls;
use rule vtMvManagerPurseMovesOnlyThroughItsFees;
use rule vtMvLiveFeeBookFallsOnlyByTheMarkOrTermination;
use rule vtMvRegisteredCurrencyKeepsItsTerms;
