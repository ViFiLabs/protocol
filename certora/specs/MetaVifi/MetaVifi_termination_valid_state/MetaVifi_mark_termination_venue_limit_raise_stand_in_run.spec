// Entry file for the venue limit at the write-down and the yield mark; adds no rule. Own file: it answers the raise.

import "../MetaVifi_state/MetaVifi_valid_state_venue_limit.spec";
import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";
import "../setup/termination/MetaVifi_mark_termination_raise_stand_in.spec";

// PROVER: the scene's own cap on the list, two, would make the invariant hold by itself; five lets a fifth venue show.
override definition MAX_AYC_VENUES() returns mathint = 5;

// UNSAFE: the first registration is out of scene, as in the core's other invariants
override definition VENUE_LIST_EXCLUDED_FUNCTION_MV(method f) returns bool =
    EXCLUDED_FUNCTION_MV(f) || REGISTRATION_DOOR_MV(f);

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// The raise itself runs as written at realizeForLoss, in the conf of the other mark and termination calls.
// UNSAFE: optimistic loop_iter 3 drops a registry past three venues.
use invariant venueListHoldsAtMostFourVenues {
    preserved with (env eFunc) { SETUP_MV(eFunc, eFunc); }
}
