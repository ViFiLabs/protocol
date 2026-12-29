// A venue's exposure cap and the cap step's limits. Own file: by topic only.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_read_dispatch.spec";

// --- high_level ---

// MV-HL-181: a zero-cap venue's trusted read gives at most its watermark.
// NOTE: The slice's usdc() answers a free token, its model of the core's USDC.
rule hlMvAZeroCapVenueReadsNoGain(env e, address venue) {
    setupMvAycCapSlice(e);
    bool twoStandIns = mvAycCapSliceListsTheTwoStandIns();
    uint256 capBefore = _AycSlice.exposureCapOf(venue);
    uint256 markedBefore = _AycSlice.markedOf(venue);

    uint256 value;
    DataTypes.VenueState state;
    uint256 updatedAt;
    value, state, updatedAt = _AycSlice.readStateOf(e, venue);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && capBefore == 0 && state == DataTypes.VenueState.Trusted => value <= markedBefore,
        "a zero-cap venue's trusted read never counts above its watermark");
}

// --- reverts ---

// MV-RV-129: a cap raise past the ramp's ceiling or step, shares of the AUM, is refused.
// NOTE: The slice's usdc() answers a free token, its model of the core's USDC; the AUM is AycLib's own line, repeated.
rule rvMvStepAdapterCapRefusesARaisePastTheStepOrTheCeiling(env e, address venue, uint256 newCap) {
    setupMvAycCapSlice(e);
    bool twoStandIns = mvAycCapSliceListsTheTwoStandIns();
    mathint oldCap = _AycSlice.exposureCapOf(venue);
    mathint aum = _AycSlice.aumOf(e);
    mathint ceiling = aum * _AycSlice.rampCeilingBps() / 10000;
    mathint step = aum * _AycSlice.rampStepBps() / 10000;

    _AycSlice.stepAdapterCap@withrevert(e, venue, newCap);
    bool reverted = lastReverted;

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && newCap > oldCap && (newCap > ceiling || newCap - oldCap > step) => reverted,
        "a raise past the ramp's ceiling or its step is refused");
}
