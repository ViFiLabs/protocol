// The first of two losses and the claim after it, from the pinned start. Own file: its path runs claimFiat.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../shared/tokens/safe_erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_between_losses_definitions.spec";
import "../setup/depth/MetaVifi_raise_slice_payout_from_idle.spec";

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

// MV-HL-363a: without the close's mark, one raise and one claim leave the second loss's starting books.
// NOTE: The code marks before the close; left out here, that mark lowers the float, one escrow and the watermark.
// NOTE: the closed currency's holder claims in the raise's block. Every book the second loss reads is compared.
rule hlMvAFirstLossAndItsClaimLeaveTheBooksTheSecondStartsFrom(env e, env eClaim) {
    setupMvClosingPoint(e);
    mvClosingPointHolder(e, eClaim);
    bytes32 a = _MetaVifiRaise.currencyAt(0);
    bytes32 b = _MetaVifiRaise.currencyAt(1);
    address venue = _MetaVifiRaise.adapters(e, 0);

    _MetaVifiRaise.raise(e);
    DataTypes.Currency closed = _MetaVifiRaise.currency(e, a);
    mathint claim = closed.sU + closed.sLossU;
    _MetaVifiRaise.claimFiat(eClaim, a, mvClosingPointHeldFt(a));

    DataTypes.Currency ca = _MetaVifiRaise.currency(e, a);
    DataTypes.Currency cb = _MetaVifiRaise.currency(e, b);
    assert(claim == MV_BETWEEN_LOSSES_CLAIM_FIRST()
        && ghostRaiseSliceClosedOf[a] && !ghostRaiseSliceClosedOf[b]
        && MV_BETWEEN_LOSSES_FIRST(ca.terminated, ca.lockedD, ca.sU, ca.hU, ca.qU, ca.bU, ca.sLossU, ca.bLossU)
        && MV_BETWEEN_LOSSES_SECOND(cb.terminated, cb.sU, cb.hU, cb.qU, cb.bU, cb.sLossU, cb.bLossU,
            ghostERC20TotalSupply256[cb.rt])
        && MV_BETWEEN_LOSSES_CORE(_MetaVifiRaise.aU(e), _MetaVifiRaise.aResU(e), _MetaVifiRaise.tU(e),
            ghostERC20Balances128[_MetaVifiRaise.usdc()][_MetaVifiRaise], _MetaVifiRaise.pendingLossSinceView(e),
            ghostWfVenueValue[venue], _MetaVifiRaise.aycMarked(e, venue)),
        "the path ends in the state where the next loss is measured");
}

// --- reachability ---

// MV-RC-302: a raise can close one currency, and its holder can then claim dollars.
rule rcMvAHolderCanClaimAfterAFirstLossClosesOneCurrency(env e, env eClaim) {
    setupMvClosingPoint(e);
    mvClosingPointHolder(e, eClaim);
    bytes32 a = _MetaVifiRaise.currencyAt(0);
    bytes32 b = _MetaVifiRaise.currencyAt(1);

    _MetaVifiRaise.raise(e);
    mathint paid = _MetaVifiRaise.claimFiat(eClaim, a, mvClosingPointHeldFt(a));

    satisfy(paid > 0 && ghostRaiseSliceClosedOf[a] && !ghostRaiseSliceClosedOf[b],
        "the closed currency pays its holder while the other stays live");
}
