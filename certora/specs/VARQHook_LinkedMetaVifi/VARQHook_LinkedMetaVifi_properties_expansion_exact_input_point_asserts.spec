// In one chosen state, what an exact USDC input draws and leaves, and that it can pass. Own file: by topic only.

import "setup/VARQHook_LinkedMetaVifi_expansion_exact_in_point.spec";

// --- high_level ---

// QM-HL-02b: in one chosen state, a fixed one-USDC input draws exactly the USDC the swap counts.
// NOTE: Proved at loop bound 1, no loop on the path, on the exact-in doors, at one point no deployment holds.
rule hlQmExactInputExpansionDrawsTheUsdcItBooksAtThePoint(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address usdc = _VARQHook.usdc();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == usdc && params.amountSpecified < 0,
        "SCOPE: an exact USDC input; QM-HL-05, QM-HL-08 and QM-HL-11 hold the other three cases");
    requireVARQHookLinkedMetaVifiExactInputPoint(e, sender, params, hookData);
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapExactInDoor(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc] + specified == openBefore,
        "the core takes exactly the USDC the swap books");
}

// QM-HL-03b: in one chosen state, a fixed one-USDC input leaves the hook's FT balance unchanged.
// NOTE: Proved at loop bound 1, no loop on the path, on the exact-in doors, at one point no deployment holds.
rule hlQmExactInputExpansionLeavesTheHooksFtUnchangedAtThePoint(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    address output = params.zeroForOne ? key.currency1 : key.currency0;
    require(input == _VARQHook.usdc() && params.amountSpecified < 0,
        "SCOPE: an exact USDC input; QM-HL-06, QM-HL-09 and QM-HL-12 hold the other three cases");
    requireVARQHookLinkedMetaVifiExactInputPoint(e, sender, params, hookData);
    mathint heldBefore = ghostERC20Balances128[output][_VARQHook];

    _VARQHook.beforeSwapExactInDoor(e, sender, key, params, hookData);

    assert(ghostERC20Balances128[output][_VARQHook] == heldBefore,
        "the hook passes on exactly the FT the core delivers");
}

// --- reachability ---

// QM-RC-01a: in one chosen state, a fixed USDC input can pass the hook into a mint.
// NOTE: Runs the exact-in doors, checked equal to the source, at bound 1, at a point no deployment holds, no desk fill.
rule rcQmThePoolManagerCanCarryAnExactInputExpansionThroughTheCoreAtThePoint(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc(), "SCOPE: the swapper pays USDC in, the expansion door");
    require(params.amountSpecified < 0, "SCOPE: the swapper fixes the USDC it pays");
    requireVARQHookLinkedMetaVifiExactInputPoint(e, sender, params, hookData);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapExactInDoor(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified < 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] > ftSupplyBefore,
        "an exact USDC input at one point mints FT in the core through the hook");
}
