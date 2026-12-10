// A venue's exposure cap and the cap step's limits. Own file: by topic only; it could join ayc_cap_slice_silent_read.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_definitions.spec";

// --- unit_tests ---

// MV-UT-37: with both stand-in venues listed, a zero-cap venue's trusted read gives at most its watermark.
// NOTE: The slice's usdc() answers a free token, its model of the core's USDC.
rule utMvAZeroCapVenueReadsNoGain(env e, address venue) {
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

// MV-RV-129: a cap step refuses a raise past the ramp's ceiling or its step, each a share of the AUM.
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
