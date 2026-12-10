// Whether a raise lowers each of two trusted venues by its share of the loss, within one unit. Own file: by topic only.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_order_definitions.spec";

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

// --- unit_tests ---

// MV-UT-206: with both venues read trusted, a raise lowers each by its share of the loss, within one unit.
// NOTE: A venue's share is the amount assigned times its fall over the two falls, so the order moves under a unit.
rule utMvARaiseOverTwoTrustedVenuesLowersEachByItsShareWithinOneUnit(env e, uint256 realized) {
    setupMvAycCapOrderSlice(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 valueA;
    DataTypes.VenueState stateA;
    uint256 timeA;
    valueA, stateA, timeA = _AycOrder.readStateOf(e, _AycVenueA);
    uint256 valueB;
    DataTypes.VenueState stateB;
    uint256 timeB;
    valueB, stateB, timeB = _AycOrder.readStateOf(e, _AycVenueB);
    require(stateA == DataTypes.VenueState.Trusted && stateB == DataTypes.VenueState.Trusted,
        "SCOPE: both venues read Trusted on their own answers");
    mathint markedA = _AycOrder.markedOf(_AycVenueA);
    mathint markedB = _AycOrder.markedOf(_AycVenueB);
    mathint fallA = to_mathint(valueA) < markedA ? markedA - valueA : 0;
    mathint fallB = to_mathint(valueB) < markedB ? markedB - valueB : 0;
    mathint falls = fallA + fallB;
    mathint assigned = to_mathint(realized) < falls ? to_mathint(realized) : falls;

    _AycOrder.lowerWatermarksForRaise(e, realized);

    mathint cutA = markedA - _AycOrder.markedOf(_AycVenueA);
    mathint cutB = markedB - _AycOrder.markedOf(_AycVenueB);
    assert(falls > 0 => cutA * falls < assigned * fallA + falls && cutA * falls + falls > assigned * fallA
        && cutB * falls < assigned * fallB + falls && cutB * falls + falls > assigned * fallB,
        "each venue's cut is its share of the assigned loss in proportion to its fall, within one unit");
}
