// The two watermark cuts' reach from one start, two venues that each lost a tenth. Own file: its own venue read model.

import "MetaVifi_ayc_cap_slice_two_lowerings.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_two_lowerings_reach_point_definitions.spec";

// The same admitted start, at one set of books.
override function setupMvTwoLowerings(env e) {
    setupMvAycCapOrderSlice(e);
    requireAycOrderAdmittedStart(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
    mvTwoCutsSettings();
    mvTwoCutsBooksAndAnswers(e);
}

// The same four cuts and the same answer, without the facts on rounded shares: every amount here is a number.
override function mvTwoLoweringsInBothOrders(env e, uint256 realized, uint256 writtenOff, mathint valueA,
    mathint valueB) returns (mathint, mathint)
{
    mvTwoCutsAmounts(realized, writtenOff);
    storage init = lastStorage;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    _AycOrder.lowerWatermarksForRaise(e, writtenOff);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    _AycOrder.lowerWatermarksForRaise(e, realized);
    _AycOrder.lowerWatermarksForRaise(e, writtenOff);

    return (_AycOrder.markedOf(_AycVenueA) - aInOrder, _AycOrder.markedOf(_AycVenueB) - bInOrder);
}

use rule rcMvTwoLoweringsCanEndTwoUnitsApartBetweenTheOrders;
