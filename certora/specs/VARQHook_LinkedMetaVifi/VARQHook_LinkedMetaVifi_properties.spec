// An exact USDC input counts in whole, draws what it counts, leaves the hook's FT, and can go through the core. Own file: by topic only.

import "setup/VARQHook_LinkedMetaVifi_expansion.spec";

// --- high_level ---

// QM-HL-01: a fixed USDC input to the VARQ hook counts in full as the swap's input.
// NOTE: Reach shown at loop bound 1 at one point through the exact-in doors, at a configuration no deployment holds.
rule hlQmExactInputExpansionBooksTheWholeUsdcInput(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc() && params.amountSpecified < 0,
        "SCOPE: an exact USDC input; QM-HL-04, QM-HL-07 and QM-HL-10 hold the other three cases");

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the swap books exactly the USDC the swapper put in");
}

// QM-HL-02: a fixed USDC input to the VARQ hook draws exactly the USDC the swap counts.
// NOTE: Its example is QM-RC-01c, at loop bound 1 through the exact-in entry functions, at a start no deployment holds.
rule hlQmExactInputExpansionDrawsTheUsdcItBooks(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address usdc = _VARQHook.usdc();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == usdc && params.amountSpecified < 0,
        "SCOPE: an exact USDC input; QM-HL-05, QM-HL-08 and QM-HL-11 hold the other three cases");
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc] + specified == openBefore,
        "the core takes exactly the USDC the swap books");
}

// QM-HL-03: a fixed USDC input to the VARQ hook leaves the hook's FT balance unchanged.
// NOTE: Its example is QM-RC-01c, at loop bound 1 through the exact-in entry functions, at a start no deployment holds.
rule hlQmExactInputExpansionLeavesTheHooksFtUnchanged(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    address output = params.zeroForOne ? key.currency1 : key.currency0;
    require(input == _VARQHook.usdc() && params.amountSpecified < 0,
        "SCOPE: an exact USDC input; QM-HL-06, QM-HL-09 and QM-HL-12 hold the other three cases");
    mathint heldBefore = ghostERC20Balances128[output][_VARQHook];

    _VARQHook.beforeSwap(e, sender, key, params, hookData);

    assert(ghostERC20Balances128[output][_VARQHook] == heldBefore,
        "the hook passes on exactly the FT the core delivers");
}

// QM-HL-02c: a fixed USDC input credits the hook in the PoolManager exactly the FT paid out.
rule hlQmExactInputExpansionCreditsTheHookExactlyTheFtItPaysOut(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    address output = params.zeroForOne ? key.currency1 : key.currency0;
    require(input == _VARQHook.usdc() && params.amountSpecified < 0,
        "SCOPE: an exact USDC input; QM-HL-08b holds the exact FT input");
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][output];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][output] + unspecified == openBefore,
        "the hook's settle claims exactly the FT the core paid into the PoolManager");
}

// --- reachability ---

// QM-RC-01: the PoolManager can carry a fixed USDC input through the VARQ hook into a mint.
rule rcQmThePoolManagerCanCarryAnExactInputExpansionThroughTheCore(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc(), "SCOPE: the swapper pays USDC in, the expansion door");
    require(params.amountSpecified < 0, "SCOPE: the swapper fixes the USDC it pays");
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified < 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] > ftSupplyBefore,
        "an exact USDC input mints FT in the core through the hook");
}
