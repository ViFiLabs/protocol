// Listing order and a raise's watermarks. Own file: by topic only; it could join ayc_cap_slice_order_watermarks.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_order_definitions.spec";

// The raise's watermark step under both listing orders, split by how a venue is read: on its own answers, as an
// empty venue whose own read failed, or as an untrusted venue that is not empty.

// MV-UT-155d: with both venues read trusted, a raise's watermarks differ by at most one unit between the orders.
// NOTE: Its premise is arithmetic: rounded-up shares of an amount over a whole's two parts exceed it by one at most.
rule utMvARaiseOverTwoTrustedVenuesLowersEachWatermarkWithinOneUnitGivenTheShareBound(env e, uint256 realized) {
    setupMvAycCapOrderSlice(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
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
    mathint lossA = valueA < _AycOrder.markedOf(_AycVenueA) ? _AycOrder.markedOf(_AycVenueA) - valueA : 0;
    mathint lossB = valueB < _AycOrder.markedOf(_AycVenueB) ? _AycOrder.markedOf(_AycVenueB) - valueB : 0;
    mathint whole = lossA + lossB;
    mathint assigned = realized < whole ? realized : whole;
    if (whole > 0) {
        require(mulDivRoundingCVL(assigned, lossA, whole, true) + mulDivRoundingCVL(assigned, lossB, whole, true)
            <= assigned + 1, "SAFE: an amount's two rounded-up shares sum to at most one unit more");
    }
    storage init = lastStorage;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aSwapped = _AycOrder.markedOf(_AycVenueA);
    mathint bSwapped = _AycOrder.markedOf(_AycVenueB);

    assert(aSwapped - aInOrder <= 1 && aInOrder - aSwapped <= 1 && bSwapped - bInOrder <= 1 && bInOrder - bSwapped <= 1,
        "a raise leaves each venue's watermark within one unit under either listing order");
}

// MV-UT-155e: with one venue empty and untrusted on its own read and the other read trusted, a raise's watermarks
// differ by at most one unit between the orders.
// NOTE: The raise counts the empty venue a trusted zero, so its loss is its whole watermark; 155d's share bound.
rule utMvARaiseOverAnEmptyUntrustedAndATrustedVenueLowersEachWatermarkWithinOneUnit(env e, uint256 realized) {
    setupMvAycCapOrderSlice(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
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
    mathint lossA = _AycOrder.markedOf(_AycVenueA);
    mathint lossB = valueB < _AycOrder.markedOf(_AycVenueB) ? _AycOrder.markedOf(_AycVenueB) - valueB : 0;
    mathint whole = lossA + lossB;
    mathint assigned = realized < whole ? realized : whole;
    if (whole > 0) {
        require(mulDivRoundingCVL(assigned, lossA, whole, true) + mulDivRoundingCVL(assigned, lossB, whole, true)
            <= assigned + 1, "SAFE: an amount's two rounded-up shares sum to at most one unit more");
    }
    storage init = lastStorage;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aSwapped = _AycOrder.markedOf(_AycVenueA);
    mathint bSwapped = _AycOrder.markedOf(_AycVenueB);

    assert(aSwapped - aInOrder <= 1 && aInOrder - aSwapped <= 1 && bSwapped - bInOrder <= 1 && bInOrder - bSwapped <= 1,
        "a raise leaves each venue's watermark within one unit under either listing order");
}

// MV-UT-155f: with both venues empty and untrusted on their own reads, a raise's watermarks differ by at most one
// unit between the orders.
// NOTE: The raise counts each a trusted zero, so each loss is its whole watermark; 155d's share bound.
rule utMvARaiseOverTwoEmptyUntrustedVenuesLowersEachWatermarkWithinOneUnit(env e, uint256 realized) {
    setupMvAycCapOrderSlice(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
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
    mathint lossA = _AycOrder.markedOf(_AycVenueA);
    mathint lossB = _AycOrder.markedOf(_AycVenueB);
    mathint whole = lossA + lossB;
    mathint assigned = realized < whole ? realized : whole;
    if (whole > 0) {
        require(mulDivRoundingCVL(assigned, lossA, whole, true) + mulDivRoundingCVL(assigned, lossB, whole, true)
            <= assigned + 1, "SAFE: an amount's two rounded-up shares sum to at most one unit more");
    }
    storage init = lastStorage;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aSwapped = _AycOrder.markedOf(_AycVenueA);
    mathint bSwapped = _AycOrder.markedOf(_AycVenueB);

    assert(aSwapped - aInOrder <= 1 && aInOrder - aSwapped <= 1 && bSwapped - bInOrder <= 1 && bInOrder - bSwapped <= 1,
        "a raise leaves each venue's watermark within one unit under either listing order");
}

// MV-UT-155g: a raise keeps the watermark of a venue untrusted on its own read and not empty, and leaves the other
// venue's watermark the same under either order.
// NOTE: The other venue is read in any state; its loss is the only one, so it takes the whole assigned amount.
rule utMvARaiseSkipsANonEmptyUntrustedVenueAndLowersTheOtherAlikeInEitherOrder(env e, uint256 realized) {
    setupMvAycCapOrderSlice(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
    uint256 valueA;
    DataTypes.VenueState stateA;
    uint256 timeA;
    valueA, stateA, timeA = _AycOrder.readStateOf(e, _AycVenueA);
    uint256 sA = _AycVenueA.stateCount();
    require(stateA != DataTypes.VenueState.Trusted
        && (_AycVenueA.refusesPrincipalAt(sA) || _AycVenueA.principalAt(sA) != 0),
        "SCOPE: venue A untrusted on its own read and not empty");
    mathint markedA = _AycOrder.markedOf(_AycVenueA);
    storage init = lastStorage;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aSwapped = _AycOrder.markedOf(_AycVenueA);
    mathint bSwapped = _AycOrder.markedOf(_AycVenueB);

    assert(aInOrder == markedA && aSwapped == markedA && bSwapped == bInOrder,
        "a raise keeps a nonempty untrusted venue's watermark and lowers the other alike under either listing order");
}

// MV-RC-79a: a raise can lower different watermarks for two listing orders through an empty venue's read.
// NOTE: The first-listed venue's own read is not Trusted, and its principal() answers 0 beside a watermark above 0.
rule rcMvARaiseCanLowerDifferentWatermarksForTwoOrdersThroughAnEmptyVenue(env e, uint256 realized) {
    setupMvAycCapOrderSlice(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
    uint256 valueA;
    DataTypes.VenueState stateA;
    uint256 timeA;
    valueA, stateA, timeA = _AycOrder.readStateOf(e, _AycVenueA);
    uint256 sA = _AycVenueA.stateCount();
    require(stateA != DataTypes.VenueState.Trusted && !_AycVenueA.refusesPrincipalAt(sA)
        && _AycVenueA.principalAt(sA) == 0 && _AycOrder.markedOf(_AycVenueA) > 0,
        "SCOPE: venue A empty and untrusted on its own read, watermark above 0");
    storage init = lastStorage;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    _AycOrder.lowerWatermarksForRaise(e, realized);

    satisfy(_AycOrder.markedOf(_AycVenueA) != aInOrder || _AycOrder.markedOf(_AycVenueB) != bInOrder,
        "the listing order can decide which venue's watermark a raise lowers");
}
