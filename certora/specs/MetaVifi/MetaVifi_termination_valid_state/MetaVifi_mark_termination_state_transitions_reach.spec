// What a mark call can return from at the termination rule's start. Own file: the reach beside the rule's copy.

import "../MetaVifi_state/MetaVifi_state_transitions.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// --- reachability ---

// MV-RC-260: a yield mark and a loss realization can each complete.
// NOTE: The rule's own start and call with its asserts left out; one witness per call.
// NOTE: The examples' starts are not real: the venue ramp's window is 0, and in one a closed currency still holds
// hub money. The code cannot hold it.
// UNSAFE: conf cuts addLiquidity from every property
rule rcMvAMarkCallReturnsFromTheTerminationRulesStart(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:markYield().selector || f.selector == sig:realizeForLoss().selector } {
    SETUP_MV(e, e);

    f(e, args);

    satisfy(true, "the mark call returns from the rule's start");
}
