// Entry file for the exercise and the protocol rate, from one start right after a registration. Own file: that start.

import "MetaVifi_termination_exercise_rate.spec";
import "../setup/termination/MetaVifi_termination_exercise_registration_point_definitions.spec";

override function requireExerciseLegsOverThisCore(bytes32 id) {
    requireExerciseRightAfterARegistration(id);
}

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    requireExerciseAtTheSupplyRatio(multiplier, denominator);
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

// NOTE: The rules as written, over the start above; their own run file takes any start.
use rule hlMvTerminationExerciseNeverLowersTheProtocolRate;
use rule hlMvTerminationExerciseRaisesTheProtocolRateByUnderOneTokenPlusItsBurn;
