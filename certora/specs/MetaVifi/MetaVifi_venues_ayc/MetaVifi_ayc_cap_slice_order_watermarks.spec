// Whether a raise lowers the same watermarks in either listing order. Own file: by topic only.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_order_definitions.spec";

// MV-UT-155: a raise lowers the same watermarks whatever the listing order of two venues.
rule utMvARaiseLowersTheSameWatermarksWhateverTheListingOrder(env e, uint256 realized) {
    setupMvAycCapOrderSlice(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
    storage init = lastStorage;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    _AycOrder.lowerWatermarksForRaise(e, realized);

    assert(_AycOrder.markedOf(_AycVenueA) == aInOrder && _AycOrder.markedOf(_AycVenueB) == bInOrder,
        "a raise leaves each venue one watermark under either listing order");
}

// MV-RC-79: a raise can lower different watermarks for two listing orders of the same venues.
rule rcMvARaiseCanLowerDifferentWatermarksForTwoListingOrders(env e, uint256 realized) {
    setupMvAycCapOrderSlice(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
    storage init = lastStorage;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    _AycOrder.lowerWatermarksForRaise(e, realized);

    satisfy(_AycOrder.markedOf(_AycVenueA) != aInOrder || _AycOrder.markedOf(_AycVenueB) != bInOrder,
        "the listing order can decide which venue's watermark a raise lowers");
}
