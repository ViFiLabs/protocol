// Entry file for the venue limit at the mark and termination calls; adds no rule. Own file: it lifts the scene's cap.

import "../MetaVifi_state/MetaVifi_valid_state_venue_limit.spec";
import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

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

// SCOPE: its conf's exclude_method leaves writeDown and markYield to the run file that answers the raise
// UNSAFE: optimistic loop_iter 3 drops a registry past three venues.
use invariant venueListHoldsAtMostFourVenues {
    preserved with (env eFunc) { SETUP_MV(eFunc, eFunc); }
}
