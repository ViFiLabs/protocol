// What each core external function can return from. Own file: the reach beside the core's assert-alone confs.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts expansion, contraction from every property

// The three set-once setters: each refuses once its address is set, as it is in every registered state, so they have
// no witness here; their refusal is a rule of its own.
definition SET_ONCE_SETTER_MV(method f) returns bool =
    f.selector == sig:setFactory(address).selector
    || f.selector == sig:setKeeper(address).selector
    || f.selector == sig:setVault(address).selector;

// --- reachability ---

// MV-RC-255: from the registered state, each core external function but the three set-once setters can return.
// NOTE: One witness per external function the core's invariants run at; every core invariant holds at the start.
// UNSAFE: swaps and registration are not checked
rule rcMvEachCoreDoorReturnsFromTheRegisteredState(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) && !f.isView && !SET_ONCE_SETTER_MV(f) } {
    setupMetaVifiValidState(e);

    f(e, args);

    satisfy(true, "the door returns from the registered state");
}
