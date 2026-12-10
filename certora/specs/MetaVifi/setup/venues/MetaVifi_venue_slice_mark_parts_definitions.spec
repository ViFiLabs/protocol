// The setup of the venue slice's mark parts spec, which imports this file: the slice's own setup, its freeze clock
// mirror, and a mirror of each venue's maximum price age.

import "MetaVifi_venue_slice_definitions.spec";
import "MetaVifi_venue_slice_mark_clock_definitions.spec";

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvVenueSliceMaxAge256 {
    axiom forall address k. ghostMvVenueSliceMaxAge256[k] >= 0 && ghostMvVenueSliceMaxAge256[k] <= max_uint256;
}

hook Sload uint256 val _WaterfallMark.ayc.params[KEY address venue].maxAge {
    require(require_uint256(ghostMvVenueSliceMaxAge256[venue]) == val, "SAFE: binds the read to the stored age");
}

hook Sstore _WaterfallMark.ayc.params[KEY address venue].maxAge uint256 val {
    ghostMvVenueSliceMaxAge256[venue] = val;
}

// The first stand-in's read at its state s is trusted: both views answer and its price time is fresh for its age.
function mvVenueSliceFirstReadsTrusted(env e, uint256 s) returns bool {
    mathint t = _AycVenueA.priceUpdatedAtAt(s);
    return !_AycVenueA.refusesValuationAt(s) && !_AycVenueA.refusesPriceUpdatedAtAt(s) && t <= e.block.timestamp
        && e.block.timestamp - t <= ghostMvVenueSliceMaxAge256[_AycVenueA];
}
