// Entry file for a whole capacity removal's delivery, mulDiv bracketed by products. Own file: that bracket.

import "MetaVifi_depth_slice_capacity_delivery.spec";

// Runs the whole capacity removal's delivery as written, mulDiv bracketed by products, so the removal's v4 liquidity
// and amount math holds none of FullMath's or OpenZeppelin's divisions.

// NOTE: The parent as written, its mulDiv bracketed by products.
use rule hlMvAWholeCapacityRemovalRaisesItsHubByTheCapacityLessOneUnit;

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
