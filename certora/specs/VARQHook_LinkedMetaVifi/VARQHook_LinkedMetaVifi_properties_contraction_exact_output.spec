// An exact USDC output credits the USDC asked, draws the FT due, leaves the hook's USDC, can go through the core. Own file: by topic only.

import "setup/VARQHook_LinkedMetaVifi_contraction.spec";

// --- high_level ---

// QM-HL-10: a fixed USDC output from the VARQ hook credits the swapper exactly the USDC asked.
rule hlQmExactOutputContractionCreditsExactlyTheUsdcAsked(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc() && params.amountSpecified > 0,
        "SCOPE: an exact USDC output; QM-HL-01, QM-HL-04 and QM-HL-07 hold the other three cases");

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the swapper is credited exactly the USDC it asked for");
}

// QM-HL-11: a fixed USDC output from the VARQ hook draws exactly the FT the swap charges.
rule hlQmExactOutputContractionDrawsTheFtItCharges(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc() && params.amountSpecified > 0,
        "SCOPE: an exact USDC output; QM-HL-02, QM-HL-05 and QM-HL-08 hold the other three cases");
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][input];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][input] + unspecified == openBefore,
        "the core takes exactly the FT the swapper is charged");
}

// QM-HL-12: a fixed USDC output from the VARQ hook leaves the hook's USDC balance unchanged.
rule hlQmExactOutputContractionLeavesTheHooksUsdcUnchanged(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address usdc = _VARQHook.usdc();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != usdc && params.amountSpecified > 0,
        "SCOPE: an exact USDC output; QM-HL-03, QM-HL-06 and QM-HL-09 hold the other three cases");
    mathint heldBefore = ghostERC20Balances128[usdc][_VARQHook];

    _VARQHook.beforeSwap(e, sender, key, params, hookData);

    assert(ghostERC20Balances128[usdc][_VARQHook] == heldBefore,
        "the hook passes on exactly the USDC the core pays out");
}

// --- reachability ---

// QM-RC-04: the PoolManager can carry a fixed USDC output through the VARQ hook from a contraction.
rule rcQmThePoolManagerCanCarryAnExactOutputContractionThroughTheCore(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc(), "SCOPE: the swapper pays FT in, the contraction door");
    require(params.amountSpecified > 0, "SCOPE: the swapper fixes the USDC it receives");
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified > 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] < ftSupplyBefore,
        "an exact USDC output burns FT in the core through the hook");
}
