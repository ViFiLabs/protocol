// Entry file for the claim cover rules, mulDiv bracketed by its two products. Own file: its own mulDiv and venue value summaries.

import "VifiUSDC_LinkedMetaVifi_properties_claim_cover.spec";

// Runs the three claim cover rules as written, on a conf at loop bound 1, with mulDiv answered by the two products
// that bracket its quotient: a counterexample is a real execution, a Verified covers one-pass executions only.

// SAFE: each stand-in's row moves through a claim as the core's read of it does, save a pull emptying a silent venue
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    // a sum past 256 bits is the library's own checked-addition revert
    return require_uint256(_AycVenueA.valuationAt(_AycVenueA.stateCount())
        + _AycVenueB.valuationAt(_AycVenueB.stateCount()));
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

// NOTE: The rule as written, checked at loop bound 1: a venue walk past one stand-in is not covered.
use rule hlUmAClaimUnderAnUnmarkedLossNeverShutsOtherClaimantsOut;

// NOTE: The rule as written, checked at loop bound 1: a venue walk past one stand-in is not covered.
use rule hlUmAClaimAtOneRawUnitOfFrictionNeverShutsOtherClaimantsOut;

// NOTE: The rule as written, checked at loop bound 1: a path found there is a path at every bound.
use rule rcUmAClaimUnderAnUnmarkedLossCanLeaveAnotherClaimantAClaim;
