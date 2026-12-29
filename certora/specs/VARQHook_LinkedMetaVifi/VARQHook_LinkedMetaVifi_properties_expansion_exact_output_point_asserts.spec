// With FT donated, an exact FT output credits the FT asked, draws the USDC charged, can go through the core. Own file: its own definitions.

import "setup/VARQHook_LinkedMetaVifi_expansion_point.spec";
import "setup/VARQHook_LinkedMetaVifi_properties_expansion_exact_output_point_asserts_definitions.spec";

// --- high_level ---

// QM-HL-04a: in one state with FT donated, a fixed one-FT output credits exactly the FT asked.
// NOTE: Proved at loop bound 1, no loop on the path, on the exact-out doors, at a point whose core holds a donated FT.
rule hlQmExactOutputExpansionCreditsExactlyTheFtAskedWithADonatedFt(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc() && params.amountSpecified > 0,
        "SCOPE: an exact FT output; QM-HL-01, QM-HL-07 and QM-HL-10 hold the other three cases");
    requireVARQHookLinkedMetaVifiExactOutputPointWithDonatedFt(e, sender, params, hookData);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapExactOutDoor(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the swapper is credited exactly the FT it asked for");
}

// QM-HL-05a: in one chosen state, a fixed one-FT output draws exactly the USDC the swap charges.
// NOTE: Proved at loop bound 1, no loop on the path, on the exact-out doors, at one point no deployment holds.
rule hlQmExactOutputExpansionDrawsTheUsdcItChargesAtThePoint(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address usdc = _VARQHook.usdc();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == usdc && params.amountSpecified > 0,
        "SCOPE: an exact FT output; QM-HL-02, QM-HL-08 and QM-HL-11 hold the other three cases");
    requireVARQHookLinkedMetaVifiExactOutputPoint(e, sender, params, hookData);
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapExactOutDoor(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc] + unspecified == openBefore,
        "the core takes exactly the USDC the swapper is charged");
}

// --- reachability ---

// QM-RC-02b: in one state with FT donated, a fixed FT output can complete a mint.
// NOTE: Runs the exact-out doors, checked equal to the source, at loop bound 1, at one point no deployment holds.
rule rcQmThePoolManagerCanCarryAnExactOutputExpansionThroughTheCoreWithADonatedFt(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc(), "SCOPE: the swapper pays USDC in, the expansion door");
    require(params.amountSpecified > 0, "SCOPE: the swapper fixes the FT it receives");
    requireVARQHookLinkedMetaVifiExactOutputPointWithDonatedFt(e, sender, params, hookData);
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
