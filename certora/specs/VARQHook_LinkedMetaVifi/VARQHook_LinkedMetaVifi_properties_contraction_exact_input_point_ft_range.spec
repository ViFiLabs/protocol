// An exact input of 0.01 to 1,000,000 FT counts in whole and can go through the core. Own file: by topic only.

import "setup/VARQHook_LinkedMetaVifi_properties_contraction_exact_input_point_ft_range_definitions.spec";

// --- high_level ---

// QM-HL-13: in one chosen state, a fixed input of 0.01 to 1,000,000 FT counts in full.
// NOTE: At the QM point, on the exact-in doors at loop bound 1. Free: the FT in; the exit size held to its root
// bracket, the answers to v4's exact-out arithmetic. Its assert holds over the range, its reach is witnessed at 1 FT.
rule hlQmAnExactInputOfTheFtRangeBooksTheWholeFtInputAtThePoint(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc(), "SCOPE: an exact FT input; QM-HL-01, QM-HL-04 and QM-HL-10 hold the rest");
    mathint f = qmPinExactInputContractionOverTheRange(e, sender, params, hookData);
    qmPinContractionPointState(e);
    mathint x = qmExitSizeAtThePoint(f);
    qmPinAnsweredPointState(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactInDoor(e, sender, key, params, hookData);
    qmContractionAnswersOverTheRangeButTheUsdc(e, f, x);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the swap books exactly the FT the swapper put in");
}

// --- reachability ---

// QM-RC-05: in one chosen state, some FT input of 0.01 to 1,000,000 can complete a contraction.
// NOTE: The witness over the same range and pins as the booking rule.
rule rcQmAnExactInputOfTheFtRangeReachesTheDesksBooksAtThePoint(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc(), "SCOPE: the swapper pays FT in, the contraction door");
    mathint f = qmPinExactInputContractionOverTheRange(e, sender, params, hookData);
    qmPinContractionPointState(e);
    mathint x = qmExitSizeAtThePoint(f);
    qmPinAnsweredPointState(e);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactInDoor(e, sender, key, params, hookData);
    qmContractionAnswersOverTheRangeButTheUsdc(e, f, x);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified < 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] < ftSupplyBefore,
        "an exact FT input burns FT in the core for USDC through the hook");
}

// QM-RC-05a: in one chosen state, a fixed input of one FT can complete a contraction.
// NOTE: The range reach's body with the FT pinned at the point rule's one FT; the free reach over the range never held
// (a Timeout). The size keeps its root bracket and the answers v4's exact-out brackets, as the range's.
// NOTE: The example's start is not real: the hook's and the core's open balances in the PoolManager are near -2^255 and
// the pool's tick does not fit its price. The code cannot hold it.
rule rcQmAnExactInputOfOneFtReachesTheDesksBooksOnTheFtRangePremises(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc(), "SCOPE: the swapper pays FT in, the contraction door");
    mathint f = qmPinExactInputContractionOverTheRange(e, sender, params, hookData);
    require(params.amountSpecified == -1000000000000000000, "SCOPE: one FT exact in, the point rule's own amount");
    qmPinContractionPointState(e);
    mathint x = qmExitSizeAtThePoint(f);
    qmPinAnsweredPointState(e);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactInDoor(e, sender, key, params, hookData);
    qmContractionAnswersOverTheRangeButTheUsdc(e, f, x);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified < 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] < ftSupplyBefore,
        "an exact input of one FT burns FT in the core for USDC through the hook");
}
