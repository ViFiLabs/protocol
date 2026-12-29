// In one chosen state, an exact FT output can go through the core. Own file: its own expansion point.

import "setup/VARQHook_LinkedMetaVifi_expansion_point.spec";

// --- reachability ---

// QM-RC-02a: in one chosen state, a fixed FT output can pass the hook from a mint.
// NOTE: Runs the exact-out doors, checked equal to the source, at loop bound 1, at one point no deployment holds.
rule rcQmThePoolManagerCanCarryAnExactOutputExpansionThroughTheCoreAtThePoint(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc(), "SCOPE: the swapper pays USDC in, the expansion door");
    require(params.amountSpecified > 0, "SCOPE: the swapper fixes the FT it receives");
    requireVARQHookLinkedMetaVifiExactOutputPoint(e, sender, params, hookData);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapExactOutDoor(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);
    require(unspecified == 755, "SCOPE: the point's USDC charged, which fixes the free net sizing");

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified > 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] > ftSupplyBefore,
        "an exact FT output at one point mints FT in the core for USDC through the hook");
}
