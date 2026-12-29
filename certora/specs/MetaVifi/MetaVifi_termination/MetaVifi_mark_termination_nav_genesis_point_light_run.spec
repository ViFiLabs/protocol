// The nav rule and its reach with the close's mark and pool pull answered. Own file: those answers.

import "MetaVifi_mark_termination_nav_genesis_point.spec";
import "../setup/termination/MetaVifi_close_no_venue_stand_ins.spec";

// The PoolManager model's removal tie is off, as in the parent.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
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

// NOTE: The parent as written; both reads of nav run the code, and neither reads what the answers replace.
use rule hlMvATerminationAtOnePinnedPointOfOneCurrencyKeepsTheVaultsNav;

// --- reachability ---

// NOTE: The parent as written, from the same start.
use rule rcMvATerminationAtOnePinnedPointOfOneCurrencyGoesThrough;
