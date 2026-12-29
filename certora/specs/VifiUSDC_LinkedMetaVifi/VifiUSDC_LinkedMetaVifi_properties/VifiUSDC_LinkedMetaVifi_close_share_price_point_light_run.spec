// The share price reach, the vault's checks and the close's mark and pull answered. Own file: the answers.

import "VifiUSDC_LinkedMetaVifi_close_share_price_point.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_close_share_price_point_stand_ins.spec";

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

// --- reachability ---

// NOTE: The parent as written, from the same start.
use rule rcUmAnEpochIsPricedAndThenTheCurrencyCloses;
