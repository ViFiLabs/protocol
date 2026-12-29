// Where the OTC desk fills, an exact USDC input counts in whole. Own file: its own fill point and mulDiv model.

import "setup/VARQHook_LinkedMetaVifi_expansion_exact_in_fill_point.spec";

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result;
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}

// --- high_level ---

// QM-HL-01a: in one state with an OTC fill, a fixed one-USDC input counts in full.
// NOTE: Runs copied exact-in entry functions at bound 1, where the desk fills, on a model's books not shown reachable.
rule hlQmExactInputExpansionBooksTheWholeUsdcInputAtTheFillPoint(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc() && params.amountSpecified < 0, "SCOPE: an exact USDC input, the door's premise");
    requireVARQHookLinkedMetaVifiExactInputFillPoint(e, sender, params, hookData);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapExactInDoor(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the swap books exactly the USDC the swapper put in");
}
