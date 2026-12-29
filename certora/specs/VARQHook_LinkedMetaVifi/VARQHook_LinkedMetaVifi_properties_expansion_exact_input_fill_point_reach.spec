// The desk can fill part of an exact USDC input through the hook. Own file: every value fixed, and the desk's cap cut.

import "setup/VARQHook_LinkedMetaVifi_expansion_exact_in_fill_point.spec";
import "setup/VARQHook_LinkedMetaVifi_properties_expansion_exact_input_fill_point_reach_definitions.spec";
import "setup/VARQHook_LinkedMetaVifi_properties_expansion_exact_input_fill_point_reach_divisions_definitions.spec";

// PROVER: the same integer as the shared mulDivRoundingCVL, read from a table of this swap's exact quotients
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    return qmFillTableQuotient(numerator, multiplier, denominator, roundingUp);
}

// --- reachability ---

// QM-RC-01c: the desk can fill part of a one-USDC swap through the hook.
// NOTE: One state no deployment holds, every value fixed: the desk takes 0.718049 USDC, the other 0.281951 USDC mints.
rule rcQmTheDeskCanFillPartOfAnExactInputExpansionThroughTheHook(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc() && params.amountSpecified < 0, "SCOPE: an exact USDC input, the door's premise");
    requireVARQHookLinkedMetaVifiExactInputFillPoint(e, sender, params, hookData);
    setupQmFillReach(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapExactInDoor(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);
    qmFillReachPoolAnswersTheSale();

    satisfy(specified == 1000000 && unspecified == 0 - QM_FILL_REACH_FT_OUT()
        && ghostMvOneCurrencyHU256 == 716612 && ghostMvOneCurrencyQU256 == 2001
        && ghostMvOneCurrencyZF256 == 3784600000000001
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 1000000000000000000000 + QM_FILL_REACH_RT_MINTED(),
        "the hook books the whole USDC: the desk's net goes to the hub, the rest mints and sells into the pool");
}
