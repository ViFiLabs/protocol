// What a declared termination can return from. Own file: the reach beside the declared termination's assert-alone conf.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// --- reachability ---

// MV-RC-254: from the registered state, a declared termination can return.
// NOTE: The start and the call of the two declared termination rules, their asserts left out.
rule rcMvADeclaredTerminationReturnsFromTheRegisteredState(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    _MetaVifi.declareTermination(e, id);

    satisfy(true, "a declared termination returns from the registered state");
}
