// Entry file for the exit's payout rule, the fill search free and mulDiv bracketed. Own file: those answers.

import "MetaVifi_high_level_venue_loss_restatements.spec";

methods {
    // SAFE: the clip returns at most the fill it is asked to size, so any such fill covers its answer
    function OtcLib._clipReverse(OtcLib.Standing memory, uint256, uint256 asked) internal
        returns (uint256) => highLevelVenueLossBooksClipFreeCVL(asked);

    // SAFE: this root feeds only the desk's NAV cap, which the clip above answers free; the exit reads optimalR
    function ExitMath.tryOptimalR(uint256, uint256, uint256, uint256) internal returns (bool, uint256) => NONDET;
}

// The clip's answer: any fill up to the one it is asked to size.
function highLevelVenueLossBooksClipFreeCVL(uint256 asked) returns uint256 {
    uint256 filled;
    require(filled <= asked, "SAFE: a clip fills at most what it is asked");
    return filled;
}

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

// NOTE: The rule as written. A free clip covers every fill the real one returns, so an assert Verified here holds
// for the code.
use rule hlMvContractionPaysOutOfTheBooksAndAtMostTheVenueLossPastTheFloat;
