// Entry file for the pair's swap rule past the prover's memory, the desk's answers free. Own file: those answers.

import "MetaVifi_currency_pair_venue_loss_restatements.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";

// PROVER: of an unregistered id only the fiat token field is zeroed: a wider start than the scene's, less to build
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

methods {
    // UNSAFE: the desk's own bookings are not run; a fill has any size and moves no book
    function OtcLib.tryForward(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256) external returns (uint256, uint256)
        => NONDET;
    function OtcLib.tryForwardExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => NONDET;
    function OtcLib.tryReverse(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256) external returns (uint256, uint256)
        => NONDET;
    function OtcLib.tryReverseExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => NONDET;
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

// NOTE: The rule as written; only the start, the desk's answers and the division change.
use rule vtMvASwapDoorForOneIdTakesFromTheOtherAtMostTheVenueLossPastTheFloat;
