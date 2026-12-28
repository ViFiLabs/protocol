// The value read for a venue gone stale. Own file: new rules only.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_definitions.spec";
import "../setup/venues/MetaVifi_ayc_fund_dispatch.spec";

// --- high_level ---

// MV-HL-262a: a venue gone stale after a trusted read reads at its watermark.
// UNSAFE: a failing read, and the zero the books count for an empty venue, are unchecked
rule hlMvASilentVenueCountsAtItsWatermark(env e1, env e2) {
    setupMvAycCapSlice(e1);
    setupEnv(e2);
    require(e2.block.timestamp > e1.block.timestamp, "SCOPE: the second read comes later, with nothing booked between");

    uint256 trustedValue;
    DataTypes.VenueState first;
    uint256 firstTime;
    trustedValue, first, firstTime = _AycSlice.readStateOf(e1, _AycVenueA);
    uint256 laterValue;
    DataTypes.VenueState later;
    uint256 laterTime;
    laterValue, later, laterTime = _AycSlice.readStateOf(e2, _AycVenueA);
    uint256 watermark = _AycSlice.markedOf(_AycVenueA);

    assert(first == DataTypes.VenueState.Trusted && later == DataTypes.VenueState.Stale => laterValue == watermark,
        "a stale read returns the venue's watermark");
}
