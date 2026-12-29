// An exact FT input counts in whole, draws the FT it counts, leaves the hook's USDC, and can go through the core. Own file: by topic only.

import "setup/VARQHook_LinkedMetaVifi_contraction.spec";

// --- high_level ---

// QM-HL-07: a fixed FT input to the VARQ hook counts in full as the swap's input.
rule hlQmExactInputContractionBooksTheWholeFtInput(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc() && params.amountSpecified < 0,
        "SCOPE: an exact FT input; QM-HL-01, QM-HL-04 and QM-HL-10 hold the other three cases");

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the swap books exactly the FT the swapper put in");
}

// QM-HL-08: a fixed FT input to the VARQ hook draws exactly the FT the swap counts.
rule hlQmExactInputContractionDrawsTheFtItBooks(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc() && params.amountSpecified < 0,
        "SCOPE: an exact FT input; QM-HL-02, QM-HL-05 and QM-HL-11 hold the other three cases");
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][input];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][input] + specified == openBefore,
        "the core takes exactly the FT the swap books");
}

// QM-HL-09: a fixed FT input to the VARQ hook leaves the hook's USDC balance unchanged.
rule hlQmExactInputContractionLeavesTheHooksUsdcUnchanged(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address usdc = _VARQHook.usdc();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != usdc && params.amountSpecified < 0,
        "SCOPE: an exact FT input; QM-HL-03, QM-HL-06 and QM-HL-12 hold the other three cases");
    mathint heldBefore = ghostERC20Balances128[usdc][_VARQHook];

    _VARQHook.beforeSwap(e, sender, key, params, hookData);

    assert(ghostERC20Balances128[usdc][_VARQHook] == heldBefore,
        "the hook passes on exactly the USDC the core pays out");
}

// QM-HL-08b: a fixed FT input credits the hook in the PoolManager exactly the USDC paid out.
rule hlQmExactInputContractionCreditsTheHookExactlyTheUsdcItPaysOut(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address usdc = _VARQHook.usdc();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != usdc && params.amountSpecified < 0,
        "SCOPE: an exact FT input; QM-HL-02c holds the exact USDC input");
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc] + unspecified == openBefore,
        "the hook's settle claims exactly the USDC the core paid into the PoolManager");
}

// --- reachability ---

// QM-RC-03: the PoolManager can carry a fixed FT input through the VARQ hook into a contraction.
// NOTE: Reach witnessed at one point through the contraction door, at a 20 bps fee and with no desk fill.
rule rcQmThePoolManagerCanCarryAnExactInputContractionThroughTheCore(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc(), "SCOPE: the swapper pays FT in, the contraction door");
    require(params.amountSpecified < 0, "SCOPE: the swapper fixes the FT it pays");
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified < 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] < ftSupplyBefore,
        "an exact FT input burns FT in the core for USDC through the hook");
}
