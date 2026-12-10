// The setup of the second venue's clock spec, which imports this file: the mark parts setup and the second read.

import "MetaVifi_venue_slice_mark_parts_definitions.spec";

// The second stand-in's read at its state s is trusted: both views answer and its price time is fresh for its age.
function mvVenueSliceSecondReadsTrusted(env e, uint256 s) returns bool {
    mathint t = _AycVenueB.priceUpdatedAtAt(s);
    return !_AycVenueB.refusesValuationAt(s) && !_AycVenueB.refusesPriceUpdatedAtAt(s) && t <= e.block.timestamp
        && e.block.timestamp - t <= ghostMvVenueSliceMaxAge256[_AycVenueB];
}
