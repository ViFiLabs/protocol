// The hook refuses a stable swap of a nonzero amount on a terminated currency. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_swap_refusal_definitions.spec";

// --- reverts ---

// MS-RV-06: the hook refuses nonzero stable swaps after termination; a planted fault's code shows the case.
rule rvMsAStableSwapRefusesATerminatedCurrency(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    setupMetaVifiLinkedssAMMHookCallKey(key);

    bool terminated = ghostMvOneCurrencyTerminated;

    _ssAMMHook.beforeSwap@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(terminated && params.amountSpecified != 0 => reverted, "no priced swap passes after the termination");
}
