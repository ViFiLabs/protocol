// A stable swap on a terminated currency can pay out of the Guarantors' reserves. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// Termination leaves the stable swap open: neither the hook nor the core's theta sync reads the termination flag.

// --- reachability ---

// MS-RC-14: a stable swap on a terminated currency can pay out of the Guarantors' reserves.
rule rcMsAStableSwapCanRunOnATerminatedCurrency(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    bool terminated = ghostMvOneCurrencyTerminated;
    uint256 reserveZeroBefore;
    uint256 reserveOneBefore;
    reserveZeroBefore, reserveOneBefore = _ssAMMHook.reserves(e);

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    uint256 reserveZeroAfter;
    uint256 reserveOneAfter;
    reserveZeroAfter, reserveOneAfter = _ssAMMHook.reserves(e);
    satisfy(terminated && (reserveZeroAfter < reserveZeroBefore || reserveOneAfter < reserveOneBefore),
        "after termination a swap still draws down a Guarantor reserve");
}
