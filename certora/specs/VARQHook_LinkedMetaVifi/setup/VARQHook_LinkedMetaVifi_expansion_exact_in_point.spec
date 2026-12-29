import "VARQHook_LinkedMetaVifi_expansion_point.spec";

// One exact USDC input expansion at the exact output point's pre-state: the same books, parameters, oracle and clock.

// One listed venue, one USDC exact in, no hook data, the PoolManager forwarding the swap, a swapper outside the scene,
// and the point's pre-state.
function requireVARQHookLinkedMetaVifiExactInputPoint(env e, address sender, Hooks.SwapParams params,
    bytes hookData)
{
    require(ghostMvAycVenuesLength == 1, "SCOPE: one listed AYC venue");
    require(params.amountSpecified == -1000000, "SCOPE: one USDC exact in (a negative amount is exact in)");
    require(hookData.length == 0, "SCOPE: no hook data");
    require(e.msg.sender == _VARQHook.poolManager(), "SCOPE: the PoolManager forwards the swap");
    require(sender != _MetaVifi && sender != _VARQHook && sender != _HelperCVL && sender != 0,
        "SCOPE: a swapper outside the scene");
    requireVARQHookLinkedMetaVifiPointState(e);
}
