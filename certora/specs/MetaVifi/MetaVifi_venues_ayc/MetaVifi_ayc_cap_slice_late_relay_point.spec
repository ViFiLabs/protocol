// The sUSDS venue read before and after its price goes stale. Own file: its first rule is expected to fail.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_late_relay_point_definitions.spec";

// --- high_level ---

// MV-HL-262b: a venue whose price went stale still counts at its last trusted read.
// UNSAFE: one venue whose price grew one day past its last mark, read twice two hours apart; we lose other starts
rule hlMvAVenueWithALateRelayCountsAtItsLastTrustedRead(env e1, env e2) {
    setupMvLateRelay(e1, e2);

    uint256 trustedValue;
    DataTypes.VenueState first;
    uint256 firstTime;
    trustedValue, first, firstTime = _AycSlice.readStateOf(e1, _AycVenueA);
    mvLateRelayTwoHoursPass();
    uint256 laterValue;
    DataTypes.VenueState later;
    uint256 laterTime;
    laterValue, later, laterTime = _AycSlice.readStateOf(e2, _AycVenueA);

    assert(first == DataTypes.VenueState.Trusted && later == DataTypes.VenueState.Stale => laterValue == trustedValue,
        "a stale read returns the value the trusted read before it gave");
}

// --- reachability ---

// MV-RC-73a: a venue whose price went stale can count 3.92 USDC below its last trusted read.
// UNSAFE: one venue whose price grew one day past its last mark, read twice two hours apart; we lose other starts
rule rcMvAVenueWithALateRelayCanCountBelowItsLastTrustedRead(env e1, env e2) {
    setupMvLateRelay(e1, e2);

    uint256 trustedValue;
    DataTypes.VenueState first;
    uint256 firstTime;
    trustedValue, first, firstTime = _AycSlice.readStateOf(e1, _AycVenueA);
    mvLateRelayTwoHoursPass();
    uint256 laterValue;
    DataTypes.VenueState later;
    uint256 laterTime;
    laterValue, later, laterTime = _AycSlice.readStateOf(e2, _AycVenueA);

    satisfy(first == DataTypes.VenueState.Trusted && later == DataTypes.VenueState.Stale
        && trustedValue == MV_LATE_RELAY_FIRST_VALUE() && to_mathint(laterValue) == MV_LATE_RELAY_BOOKED()
        && to_mathint(firstTime) == MV_LATE_RELAY_AT() && laterTime == firstTime,
        "40,040.722507 USDC on the trusted read, 40,036.801802 on the stale one");
}
