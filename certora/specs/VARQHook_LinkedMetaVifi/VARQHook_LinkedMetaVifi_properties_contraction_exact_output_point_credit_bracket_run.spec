// Entry file for the exact USDC output credit rule, mulDiv bracketed by its two products. Own file: its own mulDiv summary.

import "VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point.spec";
import "setup/VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point_credit_bracket_run_definitions.spec";

// Runs the exact-out credit at its donated-USDC point with mulDiv bracketed by its two products, and the venue
// funding the point never reaches answered with no pull, so its program holds neither the divisions nor the venue loop.
use rule hlQmExactOutputContractionCreditsExactlyTheUsdcAskedWithADonatedUsdc;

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
