// The setup and helper functions of the MetaVifi AYC cap slice's two watermark cuts spec, which imports this file.

import "MetaVifi_ayc_cap_slice_order_definitions.spec";
import "MetaVifi_ayc_cap_slice_raise_pro_rata_reach_admitted_definitions.spec";

// The scene's start: the order slice's setup, the admitted registry, the two stand-ins listed.
function setupMvTwoLowerings(env e) {
    setupMvAycCapOrderSlice(e);
    requireAycOrderAdmittedStart(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
}

// A venue's loss as a cut counts it: how far its watermark stands above the value it reads.
function mvLoweringLossOf(address venue, mathint value) returns mathint {
    mathint marked = _AycOrder.markedOf(venue);
    return value < marked ? marked - value : 0;
}

// The amount a cut hands out: what it is asked, at most the two losses.
function mvLoweringAssigned(mathint amount, mathint lossA, mathint lossB) returns mathint {
    return amount < lossA + lossB ? amount : lossA + lossB;
}

// One watermark cut, with the arithmetic of its two shares.
function mvLowerOnce(env e, uint256 amount, mathint valueA, mathint valueB) {
    mathint lossA = mvLoweringLossOf(_AycVenueA, valueA);
    mathint lossB = mvLoweringLossOf(_AycVenueB, valueB);
    mathint whole = lossA + lossB;
    mathint assigned = mvLoweringAssigned(amount, lossA, lossB);
    if (whole > 0) {
        mathint shares = mulDivRoundingCVL(assigned, lossA, whole, true)
            + mulDivRoundingCVL(assigned, lossB, whole, true);
        require(shares >= assigned && shares <= assigned + 1,
            "SAFE: an amount's two rounded-up shares sum to it or to one unit more");
    }
    _AycOrder.lowerWatermarksForRaise(e, amount);
}

// The arithmetic of two shares of one amount, at most the whole, whose losses are at most a unit apart.
function requireNearLossesTakeNearShares(mathint amount, mathint loss, mathint larger, mathint whole) {
    if (whole > 0 && amount <= whole && loss <= larger && larger <= loss + 1) {
        mathint share = mulDivRoundingCVL(amount, loss, whole, true);
        mathint largerShare = mulDivRoundingCVL(amount, larger, whole, true);
        require(share <= largerShare && largerShare <= share + 1,
            "SAFE: of an amount within the whole, a loss one unit larger takes at most one unit more");
    }
}

// Two cuts in the listing order and the same two in the swapped order, from one state; answers how far apart each
// venue's watermark ends, swapped less listed.
function mvTwoLoweringsInBothOrders(env e, uint256 realized, uint256 writtenOff, mathint valueA, mathint valueB)
    returns (mathint, mathint)
{
    storage init = lastStorage;

    mvLowerOnce(e, realized, valueA, valueB);
    mathint lossA = mvLoweringLossOf(_AycVenueA, valueA);
    mathint lossB = mvLoweringLossOf(_AycVenueB, valueB);
    mvLowerOnce(e, writtenOff, valueA, valueB);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    mvLowerOnce(e, realized, valueA, valueB);
    mathint assigned = mvLoweringAssigned(writtenOff, lossA, lossB);
    requireNearLossesTakeNearShares(assigned, lossA, mvLoweringLossOf(_AycVenueA, valueA), lossA + lossB);
    requireNearLossesTakeNearShares(assigned, mvLoweringLossOf(_AycVenueB, valueB), lossB, lossA + lossB);
    mvLowerOnce(e, writtenOff, valueA, valueB);

    return (_AycOrder.markedOf(_AycVenueA) - aInOrder, _AycOrder.markedOf(_AycVenueB) - bInOrder);
}
