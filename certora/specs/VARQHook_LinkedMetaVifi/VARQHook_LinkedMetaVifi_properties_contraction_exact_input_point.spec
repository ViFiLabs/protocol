// In one chosen state, an exact FT input counts in whole and can go through the core. Own file: by topic only.

import "VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point.spec";

// --- high_level ---

// QM-HL-07a: in one chosen state, a fixed one-FT input counts in full as the swap's input.
// NOTE: Proved at loop bound 1, no loop on the path, on the exact-in doors, at one point no deployment holds.
rule hlQmExactInputContractionBooksTheWholeFtInputAtThePoint(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc() && params.amountSpecified < 0,
        "SCOPE: an exact FT input; QM-HL-01, QM-HL-04 and QM-HL-10 hold the other three cases");
    qmPinExactInputContraction(e, sender, params, hookData);
    qmPinContractionPointState(e);
    require(ghostOptimalR(1000000000000000000, 49999999999999999999999, 3322499999999999999999992,
        1329000000000000000000) == 716614711610956,
        "PROVED: exitMathOptimalRAtTheSingleContractionPointIsTheCodesSize");
    qmPinAnsweredPointState(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactInDoor(e, sender, key, params, hookData);
    qmContractionAnswersAtThePointButTheUsdc(e, 1000000000000000000, 47578200681319834, 716000000000000, 714,
        645843187052842777622979485864, 41966);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the swap books exactly the FT the swapper put in");
}

// --- reachability ---

// QM-RC-03b: in one chosen state, a fixed FT input can pass the hook into a contraction.
// NOTE: Runs the exact-in contraction doors, checked equal to the source, at loop bound 1, at one point no deployment
// holds.
rule rcQmExactInputContractionAtThePointWithoutItsUsdcAnswersReachesTheDesksBooks(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc(), "SCOPE: the swapper pays FT in, the contraction door");
    require(params.amountSpecified < 0, "SCOPE: the swapper fixes the FT it pays");
    qmPinExactInputContraction(e, sender, params, hookData);
    qmPinContractionPointState(e);
    require(ghostOptimalR(1000000000000000000, 49999999999999999999999, 3322499999999999999999992,
        1329000000000000000000) == 716614711610956,
        "PROVED: exitMathOptimalRAtTheSingleContractionPointIsTheCodesSize");
    qmPinAnsweredPointState(e);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactInDoor(e, sender, key, params, hookData);
    qmContractionAnswersAtThePointButTheUsdc(e, 1000000000000000000, 47578200681319834, 716000000000000, 714,
        645843187052842777622979485864, 41966);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified < 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] < ftSupplyBefore,
        "an exact FT input burns FT in the core for USDC through the hook");
}
