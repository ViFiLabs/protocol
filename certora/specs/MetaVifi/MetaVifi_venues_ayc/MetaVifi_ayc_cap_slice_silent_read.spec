// A silent venue counts at its last trusted read. Own file: by topic only; it could join ayc_cap_slice.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_definitions.spec";

// MV-UT-153: a venue that goes silent counts at the value of its last trusted read.
rule utMvASilentVenueCountsAtItsLastTrustedRead(env e1, env e2) {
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

    assert(first == DataTypes.VenueState.Trusted && later == DataTypes.VenueState.Stale => laterValue == trustedValue,
        "a stale read returns the value the trusted read before it gave");
}

// MV-RC-73: a venue that goes silent can count at other than its last trusted read.
rule rcMvASilentVenueCanCountAtOtherThanItsLastTrustedRead(env e1, env e2) {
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

    satisfy(first == DataTypes.VenueState.Trusted && later == DataTypes.VenueState.Stale && laterValue != trustedValue,
        "a stale read can return other than the trusted read before it");
}
