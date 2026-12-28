// The hook mutator calls at the mark, the loss and a close. Own file: the mark scene runs these doors as written.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off in this file, as in the mark file beside it: the pull runs as written,
// bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// MV-VT-73: a mark, loss realization or termination calls hook mutators only on the registered ssAMM hook.
// UNSAFE: the yield mark, a raise's hub write-down and depth removal write nothing here; we lose their writes
rule vtMvAMarkALossOrATerminationCallsAHookMutatorOnlyOnTheRegisteredSsammHook(env e, method f, calldataarg args,
    address other)
filtered {
    f -> f.selector == sig:markYield().selector
        || f.selector == sig:realizeForLoss().selector
        || f.selector == sig:declareTermination(bytes32).selector
        || f.selector == sig:enforceTermination(bytes32).selector
} {
    SETUP_MV(e, e);

    mathint callsBefore = ghostSsCvlMutatorCalls[other];

    f(e, args);

    assert(other != ghostMvOneCurrencySsammKeyHooks => ghostSsCvlMutatorCalls[other] == callsBefore,
        "no mark, loss or close calls a hook mutator but the registered hook's");
}
