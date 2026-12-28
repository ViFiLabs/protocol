// With an FT donated, an exact FT input draws the FT it counts and can go through the core. Own file: its own definitions.

import "setup/VARQHook_LinkedMetaVifi_contraction_point.spec";
import "setup/VARQHook_LinkedMetaVifi_properties_contraction_exact_input_point_draw_definitions.spec";

// --- high_level ---

// QM-HL-08a: with an FT donated, fixed FT inputs draw exactly the swap's FT.
// NOTE: Proved at loop bound 1, no loop on the path, on the exact-in doors, at a point whose core holds a donated FT.
rule hlQmExactInputContractionDrawsTheFtItBooksWithADonatedFt(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc() && params.amountSpecified < 0,
        "SCOPE: an exact FT input; QM-HL-02, QM-HL-05 and QM-HL-11 hold the other three cases");
    qmPinExactInputContraction(e, sender, params, hookData);
    qmPinContractionPointState(e);
    require(ghostOptimalR(1000000000000000000, 49999999999999999999999, 3322499999999999999999992,
        1329000000000000000000) == 716614711610956,
        "PROVED: exitMathOptimalRAtTheSingleContractionPointIsTheCodesSize");
    qmPinAnsweredPointStateWithDonatedFt(e);
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][input];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactInDoor(e, sender, key, params, hookData);
    qmContractionAnswersAtThePointButTheTake(e, 714, 645843187052842777622979485864, 41966);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][input] + specified == openBefore,
        "the core takes exactly the FT the swap books");
}

// --- reachability ---

// QM-RC-03c: with an FT donated, a fixed FT input can complete a contraction.
// NOTE: Runs the exact-in contraction doors, checked equal to the source, at loop bound 1, at a point whose core
// holds a donated FT.
rule rcQmExactInputContractionWithADonatedFtReachesTheDesksBooks(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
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
    qmPinAnsweredPointStateWithDonatedFt(e);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactInDoor(e, sender, key, params, hookData);
    qmContractionAnswersAtThePointButTheTake(e, 714, 645843187052842777622979485864, 41966);
    qmContractionTakeAtThePointWithDonatedFt(e, 1000000000000000000, 47578200681319834, 716000000000000);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified < 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] < ftSupplyBefore,
        "an exact FT input burns FT in the core for USDC through the hook");
}
