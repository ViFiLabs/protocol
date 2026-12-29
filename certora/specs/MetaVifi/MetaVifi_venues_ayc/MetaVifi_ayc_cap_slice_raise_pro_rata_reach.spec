// Whether a raise over two trusted venues can complete and lower both. Own file: by topic only.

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

// --- reachability ---

// MV-RC-228: a raise can lower both watermarks when two trusted venues read below them.
// NOTE: The success path of the pro-rata rule's raise, past the gas check a nonzero realized amount meets first.
rule rcMvARaiseOverTwoTrustedVenuesCanCompleteAndLowerBoth(env e, uint256 realized) {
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

    _AycOrder.lowerWatermarksForRaise(e, realized);

    mathint cutA = markedA - _AycOrder.markedOf(_AycVenueA);
    mathint cutB = markedB - _AycOrder.markedOf(_AycVenueB);
    satisfy(realized > 0 && to_mathint(valueA) < markedA && to_mathint(valueB) < markedB
        && to_mathint(realized) < markedA - valueA + markedB - valueB && cutA > 0 && cutB > 0,
        "a raise over two trusted venues below their watermarks completes and lowers both");
}
