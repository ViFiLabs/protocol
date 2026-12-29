// The closing-order rule and its reach with the raise's idle steps answered. Own file: those answers.

import "MetaVifi_raise_slice_closing_order_point.spec";
import "../setup/depth/MetaVifi_raise_slice_closing_order_point_answers.spec";
import "../setup/depth/MetaVifi_raise_slice_one_call_cuts.spec";

// PROVER: both rules call the raise alone, so claimFiat leaves the scene with the calls the shared file cuts
methods {
    function _MetaVifiRaise.claimFiat(bytes32, uint256) external returns (uint256) => NONDET DELETE;
}

// UNSAFE: the holders' FT and the locked rate of a close are given for the pinned books, not read off the pools
override function raiseSliceWritingCloseCVL(bytes32 id) returns uint256 {
    return mvClosingPointCloseCVL(id);
}

// PROVER: the same integer as the shared mulDivRoundingCVL, bracketed by products instead of / and %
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

// NOTE: The parent as written, from the same start; the closing loop and the cut of the claims run the code.
use rule hlMvNoRaiseClosesAStrongerCurrencyAndSparesAWeakerOneFromOneStart;

// --- reachability ---

// NOTE: The parent as written, from the same start.
use rule rcMvARaiseCanMeetALossPastTheVaultsBooksFromOneStart;
