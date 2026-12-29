// Entry file for the exit headroom rule with the desk off, the reverse desk answered. Own file: that answer.

import "MetaVifi_high_level_venue_loss_restatements.spec";

methods {
    // SAFE: a zero reverse price returns no fill and no payout, the code's own early return
    // SAFE: the entry's observer write, read by nothing after it on this path, and its reverts are dropped
    function OtcLib.tryReverse(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256) external returns (uint256, uint256)
        => highLevelVenueLossReverseDeskOffCVL();
    function OtcLib.tryReverseExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => highLevelVenueLossReverseDeskOffCVL();
}

// The reverse desk's answer at a zero reverse price: nothing filled or paid, the premise checked at the call.
function highLevelVenueLossReverseDeskOffCVL() returns (uint256, uint256) {
    assert(ghostMvOneOtcPRev128 == 0, "the reverse desk is answered only where its price is zero");
    return (0, 0);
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

// NOTE: The rule as written; its own premise sets the reverse price to zero, where the code fills nothing.
use rule hlMvContractionWithTheDeskOffLowersHeadroomByAtMostTheVenueLossPastTheFloat;
