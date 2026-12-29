// With FT donated, an exact USDC output draws the FT it charges and can go through the core. Own file: its own definitions.

import "VARQHook_LinkedMetaVifi_properties_contraction_exact_input_point_draw.spec";
import "setup/VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point_draw_definitions.spec";

// --- high_level ---

// QM-HL-11a: with 1400 FT donated, fixed USDC outputs draw exactly the FT charged.
// NOTE: Proved at loop bound 1, no loop on the path, on the exact-out doors, at one chosen point whose core holds 1400
// donated FT.
rule hlQmExactOutputContractionDrawsTheFtItChargesWithADonatedFt(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc() && params.amountSpecified > 0,
        "SCOPE: an exact USDC output; QM-HL-02, QM-HL-05 and QM-HL-08 hold the other three cases");
    qmPinExactOutputContraction(e, sender, params, hookData);
    qmPinContractionPointState(e);
    qmPinAnsweredPointStateWithFtDonatedForAnExit(e);
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][input];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactOutDoor(e, sender, key, params, hookData);
    qmContractionAnswersAtThePointButTheTake(e, 1000000, 645856120825615296439373085011, 41966);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][input] + unspecified == openBefore,
        "the core takes exactly the FT the swapper is charged");
}

// --- reachability ---

// QM-RC-04c: with 1400 FT donated, a fixed USDC output can complete a contraction.
// NOTE: Runs the exact-out contraction doors, checked equal to the source, at loop bound 1, at one chosen point whose
// core holds 1400 donated FT.
rule rcQmExactOutputContractionWithADonatedFtReachesTheDesksBooks(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input != _VARQHook.usdc(), "SCOPE: the swapper pays FT in, the contraction door");
    require(params.amountSpecified > 0, "SCOPE: the swapper fixes the USDC it receives");
    qmPinExactOutputContraction(e, sender, params, hookData);
    qmPinContractionPointState(e);
    qmPinAnsweredPointStateWithFtDonatedForAnExit(e);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapContractionExactOutDoor(e, sender, key, params, hookData);
    qmContractionAnswersAtThePointButTheTake(e, 1000000, 645856120825615296439373085011, 41966);
    qmContractionTakeAtTheExactOutputPointWithFtDonatedForAnExit(e, 1398249211611373348584, 66584566611373348584,
        1002005000000000000);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified > 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] < ftSupplyBefore,
        "an exact USDC output burns FT in the core through the hook");
}
