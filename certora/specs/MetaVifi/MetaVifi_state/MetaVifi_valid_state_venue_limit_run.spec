// Entry file for the venue limit invariant in the core's scene. Own file: the invariant's file carries no setup.

import "MetaVifi_valid_state_venue_limit.spec";
import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

// PROVER: the scene's own cap on the list, two, would make the invariant hold by itself; five lets a fifth venue show.
override definition MAX_AYC_VENUES() returns mathint = 5;

// UNSAFE: the first registration is out of scene, as in the core's other invariants
override definition VENUE_LIST_EXCLUDED_FUNCTION_MV(method f) returns bool =
    EXCLUDED_FUNCTION_MV(f) || REGISTRATION_DOOR_MV(f);

// The setup binds the vault, factory and keeper, so each setter reverts on its first line, as the binders-once-set
// rules state; none of the three writes the venue list.
// UNSAFE: optimistic loops drop a registry past three venues, past five at listing and delisting.
use invariant venueListHoldsAtMostFourVenues {
    preserved with (env eFunc) { SETUP_MV(eFunc, eFunc); }
}
