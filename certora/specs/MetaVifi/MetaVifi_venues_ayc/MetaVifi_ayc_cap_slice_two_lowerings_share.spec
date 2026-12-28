// Each venue's share over a raise that lowers the watermarks twice. Own file: the bracketed quotient below.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_order_definitions.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_raise_pro_rata_reach_admitted_definitions.spec";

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

// --- high_level ---

// MV-HL-288a: two watermark cuts take each trusted venue's share of the loss, within two units.
// UNSAFE: the two cuts run back to back; we lose the closes between them
rule hlMvTwoLoweringsOverTwoTrustedVenuesCutEachByItsShareWithinTwoUnits(env e, uint256 realized, uint256 writtenOff)
{
    setupMvAycCapOrderSlice(e);
    requireAycOrderAdmittedStart(e);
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
    mathint assigned = realized + writtenOff < falls ? realized + writtenOff : falls;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    _AycOrder.lowerWatermarksForRaise(e, writtenOff);

    mathint cutA = markedA - _AycOrder.markedOf(_AycVenueA);
    mathint cutB = markedB - _AycOrder.markedOf(_AycVenueB);
    assert(falls > 0 => cutA * falls < assigned * fallA + 2 * falls && cutA * falls + 2 * falls > assigned * fallA
        && cutB * falls < assigned * fallB + 2 * falls && cutB * falls + 2 * falls > assigned * fallB,
        "each venue's whole cut is its share of the two amounts in proportion to its fall, within two units");
}
