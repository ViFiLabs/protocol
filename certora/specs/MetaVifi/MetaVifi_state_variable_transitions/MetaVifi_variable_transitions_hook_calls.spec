// No call reaches a hook mutator but the currency's own hook. Own file: its own definitions file (access_control_definitions).

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_access_control_definitions.spec";

// MV-VT-27: no external function calls a hook mutator on any address but the currency's registered ssAMM hook.
// NOTE: markYield, realizeForLoss and both termination functions call no hook mutator.
rule vtMvNoDoorCallsAHookMutatorButTheRegisteredSsammHook(env e, method f, calldataarg args, address other)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    mathint callsBefore = ghostSsCvlMutatorCalls[other];

    f(eFunc, args);

    assert(other != ghostMvOneCurrencySsammKeyHooks => ghostSsCvlMutatorCalls[other] == callsBefore,
        "a door reaches no hook mutator but the registered hook's");
}
