// With USDC donated, what an exact USDC output credits and leaves, and that it can pass. Own file: by topic only.

import "setup/VARQHook_LinkedMetaVifi_contraction_point.spec";
import "setup/VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point_definitions.spec";

// --- high_level ---

// QM-HL-12a: with USDC donated, fixed USDC outputs leave the hook's USDC unchanged.
// NOTE: Proved at loop bound 1, no loop on the path, on the exact-out doors, at a point whose core holds donated USDC.
rule hlQmExactOutputContractionLeavesTheHooksUsdcUnchangedWithADonatedUsdc(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address usdc = _VARQHook.usdc();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != usdc && params.amountSpecified > 0,
        "SCOPE: an exact USDC output; QM-HL-03, QM-HL-06 and QM-HL-09 hold the other three cases");
    qmPinExactOutputContraction(e, sender, params, hookData);
    qmPinContractionPointState(e);
    qmPinAnsweredPointStateWithDonatedUsdc(e);
    mathint heldBefore = ghostERC20Balances128[usdc][_VARQHook];

    _VARQHook.beforeSwapContractionExactOutDoor(e, sender, key, params, hookData);

    qmContractionAnswersAtThePointButTheUsdc(e, 1398249211611373348584, 66584566611373348584, 1002005000000000000,
        1000000, 645856120825615296439373085011, 41966);
    assert(ghostERC20Balances128[usdc][_VARQHook] == heldBefore,
        "the hook passes on exactly the USDC the core pays out");
}

// QM-HL-10a: with USDC donated, fixed USDC outputs credit exactly the USDC asked.
// NOTE: Proved at loop bound 1, no loop on the path, on the exact-out doors, at a point whose core holds donated USDC.
rule hlQmExactOutputContractionCreditsExactlyTheUsdcAskedWithADonatedUsdc(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc() && params.amountSpecified > 0,
        "SCOPE: an exact USDC output; QM-HL-01, QM-HL-04 and QM-HL-07 hold the other three cases");
    qmPinExactOutputContraction(e, sender, params, hookData);
    qmPinContractionPointState(e);
    qmPinAnsweredPointStateWithDonatedUsdc(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactOutDoor(e, sender, key, params, hookData);
    qmContractionAnswersAtThePointButTheUsdc(e, 1398249211611373348584, 66584566611373348584, 1002005000000000000,
        1000000, 645856120825615296439373085011, 41966);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the swapper is credited exactly the USDC it asked for");
}

// --- reachability ---

// QM-RC-04b: with USDC donated, a fixed USDC output can complete a contraction.
// NOTE: Runs the exact-out contraction doors, checked equal to the source, at loop bound 1, at one point no deployment
// holds.
rule rcQmExactOutputContractionWithADonatedUsdcReachesTheDesksBooks(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc(), "SCOPE: the swapper pays FT in, the contraction door");
    require(params.amountSpecified > 0, "SCOPE: the swapper fixes the USDC it receives");
    qmPinExactOutputContraction(e, sender, params, hookData);
    qmPinContractionPointState(e);
    qmPinAnsweredPointStateWithDonatedUsdc(e);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactOutDoor(e, sender, key, params, hookData);
    qmContractionAnswersAtThePointButTheUsdc(e, 1398249211611373348584, 66584566611373348584, 1002005000000000000,
        1000000, 645856120825615296439373085011, 41966);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified > 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] < ftSupplyBefore,
        "an exact USDC output burns FT in the core through the hook");
}
