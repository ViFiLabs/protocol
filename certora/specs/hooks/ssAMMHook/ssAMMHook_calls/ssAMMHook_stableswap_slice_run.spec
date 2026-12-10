// Entry file for the slice's rules, mulDiv bracketed by its two products. Own file: its own mulDiv summary.

import "ssAMMHook_stableswap_slice.spec";

override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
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

use rule hlSsInvariantNeverFallsWhenTheFirstReserveGrows;
use rule hlSsInvariantNeverFallsWhenTheSecondReserveGrows;
use rule hlSsSolvedReserveNeverGrowsWithTheKnownReserve;
use rule hlSsSolvedReserveNeverFallsWithTheInvariant;
use rule hlSsInvariantNeverExceedsTheSumOfItsReserves;
use rule hlSsInvariantIsSymmetricWithinTwoWei;
use rule rcSsTheSliceCanSolveAnInvariantOnTheBox;
use rule rcSsTheSliceCanSolveAReserveOnTheBox;
use rule hlSsInvariantOfEqualReservesIsTheirSum;
