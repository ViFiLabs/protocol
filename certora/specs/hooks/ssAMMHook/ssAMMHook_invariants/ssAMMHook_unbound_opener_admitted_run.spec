// Entry file for the one-opener rule, the hook as its writers leave it. Own file: the hook's admitted start.

import "ssAMMHook_unbound_opener.spec";
import "../setup/ssAMMHook_admitted_start_definitions.spec";

// The scene's contracts, which the hook's start refuses as its PoolManager or a leg.
definition SS_START_SCENE_CONTRACT(address a) returns bool = a == _ssAMMHook || a == _HelperCVL;

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SCOPE: the binding state is free, so a hook before initialize, before bindCurrency and bound all start here
override function setupssAMMHookBindMode() {
}

// The scene's boundaries, empty, then the hook's admitted start: the binding all zero before initialize writes it,
// naming the hook after, so a counterexample does not start from a hook no writer leaves.
override function setupBoundariesssAMMHook() {
    requireSsAMMHookAdmittedStart();
}

// NOTE: The rule as written, over the setup above.
use rule rvSsThePoolAdmitsOneOpenerOnly;
