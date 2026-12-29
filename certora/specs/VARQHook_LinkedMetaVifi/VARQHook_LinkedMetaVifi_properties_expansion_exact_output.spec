// An exact FT output credits the FT asked, draws the USDC charged, leaves the hook's FT, can go through the core. Own file: by topic only.

import "setup/VARQHook_LinkedMetaVifi_expansion.spec";

// --- high_level ---

// QM-HL-04: a fixed FT output from the VARQ hook credits the swapper exactly the FT asked.
// NOTE: Reach shown at loop bound 1 at one point through the exact-out doors, at a configuration no deployment holds.
rule hlQmExactOutputExpansionCreditsExactlyTheFtAsked(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc() && params.amountSpecified > 0,
        "SCOPE: an exact FT output; QM-HL-01, QM-HL-07 and QM-HL-10 hold the other three cases");

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the swapper is credited exactly the FT it asked for");
}

// QM-HL-05: a fixed FT output from the VARQ hook draws exactly the USDC the swap charges.
// NOTE: Reach shown by the credit rule's witness, same program, bound 1, at a configuration no deployment holds.
rule hlQmExactOutputExpansionDrawsTheUsdcItCharges(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address usdc = _VARQHook.usdc();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == usdc && params.amountSpecified > 0,
        "SCOPE: an exact FT output; QM-HL-02, QM-HL-08 and QM-HL-11 hold the other three cases");
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc] + unspecified == openBefore,
        "the core takes exactly the USDC the swapper is charged");
}

// QM-HL-06: a fixed FT output from the VARQ hook leaves the hook's FT balance unchanged.
// NOTE: Reach shown by the credit rule's witness, same program, bound 1, at a configuration no deployment holds.
rule hlQmExactOutputExpansionLeavesTheHooksFtUnchanged(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    address output = params.zeroForOne ? key.currency1 : key.currency0;
    require(input == _VARQHook.usdc() && params.amountSpecified > 0,
        "SCOPE: an exact FT output; QM-HL-03, QM-HL-09 and QM-HL-12 hold the other three cases");
    mathint heldBefore = ghostERC20Balances128[output][_VARQHook];

    _VARQHook.beforeSwap(e, sender, key, params, hookData);

    assert(ghostERC20Balances128[output][_VARQHook] == heldBefore,
        "the hook passes on exactly the FT the core delivers");
}

// --- reachability ---

// QM-RC-02: the PoolManager can carry a fixed FT output through the VARQ hook from a mint.
rule rcQmThePoolManagerCanCarryAnExactOutputExpansionThroughTheCore(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc(), "SCOPE: the swapper pays USDC in, the expansion door");
    require(params.amountSpecified > 0, "SCOPE: the swapper fixes the FT it receives");
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified > 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] > ftSupplyBefore,
        "an exact FT output mints FT in the core for USDC through the hook");
}
