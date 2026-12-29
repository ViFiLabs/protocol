// The listing order over a raise's two watermark cuts, realized amount and write-off. Own file: by topic.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_two_lowerings_definitions.spec";

// --- high_level ---

// MV-HL-264h: with two trusted venues, two watermark cuts end within two units in either order.
// UNSAFE: the two cuts run back to back; we lose the closes between them
rule hlMvTwoLoweringsOverTwoTrustedVenuesEndWithinTwoUnitsInEitherOrder(env e, uint256 realized, uint256 writtenOff) {
    setupMvTwoLowerings(e);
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

    mathint apartA;
    mathint apartB;
    apartA, apartB = mvTwoLoweringsInBothOrders(e, realized, writtenOff, valueA, valueB);

    assert(apartA <= 2 && apartA >= -2 && apartB <= 2 && apartB >= -2,
        "two cuts leave each watermark within two units under either listing order");
}

// MV-HL-264i: with one venue empty, one trusted, two cuts end within two units in either order.
// UNSAFE: the two cuts run back to back; we lose the closes between them
rule hlMvTwoLoweringsOverAnEmptyAndATrustedVenueEndWithinTwoUnitsInEitherOrder(env e, uint256 realized,
    uint256 writtenOff)
{
    setupMvTwoLowerings(e);
    uint256 valueA;
    DataTypes.VenueState stateA;
    uint256 timeA;
    valueA, stateA, timeA = _AycOrder.readStateOf(e, _AycVenueA);
    uint256 valueB;
    DataTypes.VenueState stateB;
    uint256 timeB;
    valueB, stateB, timeB = _AycOrder.readStateOf(e, _AycVenueB);
    uint256 sA = _AycVenueA.stateCount();
    require(stateA != DataTypes.VenueState.Trusted && !_AycVenueA.refusesPrincipalAt(sA)
        && _AycVenueA.principalAt(sA) == 0, "SCOPE: venue A empty and untrusted on its own read");
    require(stateB == DataTypes.VenueState.Trusted, "SCOPE: venue B read Trusted on its own answers");

    mathint apartA;
    mathint apartB;
    apartA, apartB = mvTwoLoweringsInBothOrders(e, realized, writtenOff, 0, valueB);

    assert(apartA <= 2 && apartA >= -2 && apartB <= 2 && apartB >= -2,
        "two cuts leave each watermark within two units under either listing order");
}

// MV-HL-264j: with both venues empty, two watermark cuts end within two units in either order.
// UNSAFE: the two cuts run back to back; we lose the closes between them
rule hlMvTwoLoweringsOverTwoEmptyVenuesEndWithinTwoUnitsInEitherOrder(env e, uint256 realized, uint256 writtenOff) {
    setupMvTwoLowerings(e);
    uint256 valueA;
    DataTypes.VenueState stateA;
    uint256 timeA;
    valueA, stateA, timeA = _AycOrder.readStateOf(e, _AycVenueA);
    uint256 valueB;
    DataTypes.VenueState stateB;
    uint256 timeB;
    valueB, stateB, timeB = _AycOrder.readStateOf(e, _AycVenueB);
    uint256 sA = _AycVenueA.stateCount();
    uint256 sB = _AycVenueB.stateCount();
    require(stateA != DataTypes.VenueState.Trusted && !_AycVenueA.refusesPrincipalAt(sA)
        && _AycVenueA.principalAt(sA) == 0, "SCOPE: venue A empty and untrusted on its own read");
    require(stateB != DataTypes.VenueState.Trusted && !_AycVenueB.refusesPrincipalAt(sB)
        && _AycVenueB.principalAt(sB) == 0, "SCOPE: venue B empty and untrusted on its own read");

    mathint apartA;
    mathint apartB;
    apartA, apartB = mvTwoLoweringsInBothOrders(e, realized, writtenOff, 0, 0);

    assert(apartA <= 2 && apartA >= -2 && apartB <= 2 && apartB >= -2,
        "two cuts leave each watermark within two units under either listing order");
}

// --- reachability ---

// MV-RC-279: with two trusted venues, two watermark cuts can end two units apart between the orders.
// PROVER: runs alone in ayc_cap_slice_two_lowerings_reach.conf; beside the three bounds it ran out of heap
rule rcMvTwoLoweringsCanEndTwoUnitsApartBetweenTheOrders(env e, uint256 realized, uint256 writtenOff) {
    setupMvTwoLowerings(e);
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

    mathint apartA;
    mathint apartB;
    apartA, apartB = mvTwoLoweringsInBothOrders(e, realized, writtenOff, valueA, valueB);

    satisfy(apartA == 2, "the two orders leave one venue's watermark two units apart");
}
