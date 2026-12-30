// Entry file for the pair's two claims past the prover's memory, the venue payout in one step. Own file: that answer.

import "MetaVifi_currency_pair_venue_loss_restatements.spec";
import "../setup/venues/MetaVifi_ayc_fund_charged_top_up.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";

// PROVER: of an unregistered id only the fiat token field is zeroed: a wider start than the scene's, less to build
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

methods {
    // SAFE: the claims read this loss only to refuse, so a free answer keeps every claim the code pays
    function TerminationLib._lossPastVault(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        DataTypes.AycRegistry storage, mapping(address => uint256) storage, DataTypes.CoreContext memory, bool)
        internal
        returns (uint256, uint256, uint256, bool) => NONDET;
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

// PROVER: only this run's functions, so each instance carries two bodies and not all eighteen
override function callWithId(env e, method f, bytes32 id) {
    uint256 x;
    address who;
    if (f.selector == sig:claimFiat(bytes32, uint256).selector) {
        _MetaVifi.claimFiat(e, id, x);
    } else if (f.selector == sig:claimRent(bytes32, address).selector) {
        _MetaVifi.claimRent(e, id, who);
    } else {
        assert(false, "this run calls only the two claims");
    }
}

// NOTE: The rules as written; only the start, the payout's funding, the loss that refuses a claim and the division
// change.
use rule vtMvAFiatClaimTakesPastItsPayoutAtMostTheVenueLossPastTheFloat;
use rule vtMvARentClaimTakesFromTheOtherBooksAtMostTheVenueLossPastTheFloat;
use rule vtMvDoorForOneIdTakesFromTheOtherAtMostTheVenueLossPastTheFloat;
