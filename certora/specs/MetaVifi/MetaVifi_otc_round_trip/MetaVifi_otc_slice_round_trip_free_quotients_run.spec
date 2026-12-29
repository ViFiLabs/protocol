// The round trips across a print with the divisions and the standing read answered free. Own file: those answers.

import "MetaVifi_otc_slice_round_trip_print.spec";
import "MetaVifi_otc_slice_round_trip_any_print.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_free_standing.spec";

// NOTE: The rules as written; the free answers cover every value the code reads, so a pass holds for the code, while a
// counterexample's quotients are checked against the exact integers before it is read.
use rule hlMvAnOtcRoundTripAcrossAPrintPaysOutNoMoreThanItTook;
use rule hlMvAnOtcRoundTripAcrossAnyPrintPaysOutNoMoreThanItTook;

// PROVER: one quotient per input in place of the division; a quotient past 256 bits is answered, not refused, which
// only adds runs
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    return ghostOtcQuotient(require_uint256(numerator), require_uint256(multiplier), require_uint256(denominator),
        roundingUp);
}

// PROVER: one quotient per input in place of the division rounded up
override function ceilDivCVL(uint256 a, uint256 b) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    if (b == 0) {
        revert("ceilDiv divides by zero");
    }
    return ghostOtcCeilQuotient(a, b);
}
