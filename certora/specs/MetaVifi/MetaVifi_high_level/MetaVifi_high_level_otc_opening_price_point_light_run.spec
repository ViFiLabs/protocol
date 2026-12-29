// The opening-price rule with the code its purchase never reaches cut away. Own file: those cuts.

import "MetaVifi_high_level_otc_opening_price_point.spec";
import "../setup/otc/MetaVifi_desk_opening_price_light_cuts.spec";
import "../setup/otc/MetaVifi_desk_opening_price_light_divisions.spec";

// PROVER: the same integer as the shared mulDivRoundingCVL, from a table of exact quotients or bracketed by products
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint known = mvDeskPointTableQuotient(numerator, multiplier, denominator, roundingUp);
    if (known >= 0) {
        if (known > max_uint256) {
            revert("mulDiv overflows 256 bits");
        }
        return assert_uint256(known);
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

// NOTE: The rule as written, from the same start; the mint, the pool's swap and the desk's fill run the code.
use rule hlMvADeskFillAtTheOpeningPriceGivesAtLeastTheVarqLegsFtAtOnePoint;
