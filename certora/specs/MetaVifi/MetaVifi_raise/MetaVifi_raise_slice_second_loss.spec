// The second of two losses, from the one state the first and its claim leave. Own file: it starts between the two.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_between_losses_definitions.spec";
import "../setup/depth/MetaVifi_raise_slice_real_registration_definitions.spec";

// PROVER: the claim comes before this start, so no rule here calls claimFiat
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

// MV-HL-363b: after a first loss and its claims, a second cuts the weaker's holders no harder.
// NOTE: the first loss closed the currency with the larger vault fee book, and its holder claimed. This rule counts
// only while the first half and its reach are Verified. One raw USDC unit of rounding is allowed.
// UNSAFE: it starts after a first loss and its claim, proved apart with no mark before the close; no run plays both
rule hlMvAfterTheFirstClaimsASecondLossCutsTheWeakerNoHarder(env e) {
    setupMvBetweenLosses(e);
    mvRaisePinTheBooksBetweenTheLosses(e);
    bytes32 a = _MetaVifiRaise.currencyAt(0);
    bytes32 b = _MetaVifiRaise.currencyAt(1);
    // The one write of a venue on this scene, before the only call that reads it.
    address venue = _MetaVifiRaise.adapters(e, 0);
    ghostWfVenueValue[venue] = require_uint256(ghostWfVenueValue[venue] - MV_CLOSING_POINT_SECOND_LOSS());

    _MetaVifiRaise.raise(e);

    DataTypes.Currency ca = _MetaVifiRaise.currency(e, a);
    DataTypes.Currency cb = _MetaVifiRaise.currency(e, b);
    mathint claimB = cb.sU + cb.sLossU;
    assert(cb.sLossU * MV_BETWEEN_LOSSES_CLAIM_FIRST() <= (ca.sLossU + 1) * claimB,
        "the weaker currency's holders lose no larger part of their claim");
}

// --- reachability ---

// MV-RC-303: after a first loss and its claims, a second raise can close the other currency.
rule rcMvASecondLossCanCloseTheOtherCurrency(env e) {
    setupMvBetweenLosses(e);
    mvRaisePinTheBooksBetweenTheLosses(e);
    address venue = _MetaVifiRaise.adapters(e, 0);
    ghostWfVenueValue[venue] = require_uint256(ghostWfVenueValue[venue] - MV_CLOSING_POINT_SECOND_LOSS());

    _MetaVifiRaise.raise(e);

    satisfy(ghostRaiseSliceClosedOf[_MetaVifiRaise.currencyAt(1)], "the raise completes and closes the last one");
}
