// A live currency's marks and its circulating fiat add up to its redemption supply. Own file: one identity, BIG.

import "MetaVifi_nav_slice_live_part.spec";

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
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

// --- unit_tests ---

// MV-UT-235: with all its redemption tokens pooled or parked, the one live currency's marks and circulating fiat,
// each over the mark's divisor, sum to that supply, within five floors and supply / divisor.
// NOTE: The protocol rate is floored, so the exact sum is the supply plus its remainder over the divisor.
rule utMvALiveCurrencysMarksAndCirculatingFiatAddUpToItsRedemptionSupply() {
    bytes32 id = _NavSlice.currencyAt(0);
    uint256 supplyR = ghostWfTokenSupply[_NavSlice.redemptionTokenOf(id)];
    uint256 supplyF = ghostWfTokenSupply[_NavSlice.fiatTokenOf(id)];
    mathint parkedR = _NavSlice.parkedRedemptionOf(id);
    mathint parkedF = _NavSlice.parkedFiatOf(id);
    require(_NavSlice.currencyCount() == 1 && _NavSlice.fiatTokenOf(id) != 0 && !_NavSlice.isTerminated(id)
        && supplyR > 0, "SCOPE: one live currency with redemption tokens outstanding");
    require(ghostNavSlicePoolRedemption + parkedR == supplyR,
        "SCOPE: every redemption token sits in the pool position or parked, none in circulation");
    require(ghostNavSlicePoolFiat + parkedF <= supplyF, "SAFE: the pool's and the parked fiat are part of its supply");

    // the mark's divisor, the protocol rate plus the vpAMM price, as the marks read it
    mathint divisor = mulDivDownCVL(supplyF, 1000000000000000000, supplyR) + ghostNavSliceRho;
    mathint headroomUsdc = _NavSlice.escrowOf(id) - supplyR / 1000000000000;

    uint256 navWad = _NavSlice.navWad();

    mathint marks = navWad
        - (_NavSlice.floatOf() + _NavSlice.vaultFeeOf(id) + _NavSlice.hubOf(id) + headroomUsdc) * 1000000000000;
    mathint circulating = (supplyF - ghostNavSlicePoolFiat - parkedF) * 1000000000000000000 / divisor;
    mathint total = marks + circulating;
    assert(total > supplyR - 5 && total * divisor < supplyR * divisor + supplyR,
        "the marks and the circulating fiat add up to the redemption supply, within the floors");
}
