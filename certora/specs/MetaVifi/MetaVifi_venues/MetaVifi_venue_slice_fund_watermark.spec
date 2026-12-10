import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// Venue A answers its value and report reads, and its value sits above its watermark: a gain no mark has booked.
function requireVenueAHoldsAnUnbookedGain(uint256 stateA) {
    require(!_AycVenueA.refusesValuationAt(stateA) && !_AycVenueA.refusesWithdrawableAt(stateA),
        "SCOPE: venue A answers its value and report reads");
    require(_AycVenueA.valuationAt(stateA) > _WaterfallMark.watermarkOf(_AycVenueA),
        "SCOPE: venue A's value sits above its watermark, a gain no mark has booked");
}

// Venue A is honest for the pull: at the state the pull starts from, it pays and reports consumed exactly the ask.
function requireVenueAPaysExactlyItsAsk(uint256 stateA) {
    uint256 asked = _AycVenueA.lastAsked();
    require(_AycVenueA.deliveredAt(stateA) == asked && _AycVenueA.consumedAt(stateA) == asked,
        "SCOPE: an honest venue A, which pays and reports consumed exactly what it is asked");
}

// MV-UT-152: a payout never takes a venue's unbooked gain out unbooked: its watermark falls by all it consumed.
rule utMvAPayoutLowersAVenuesWatermarkByAllItConsumed(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    requireVenueAHoldsAnUnbookedGain(stateA);
    mathint watermark = _WaterfallMark.watermarkOf(_AycVenueA);
    uint256 callsBefore = _AycVenueA.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    requireVenueAPaysExactlyItsAsk(stateA);
    uint256 next = mvVenueNextState(stateA);
    bool emptied = !_AycVenueA.refusesPrincipalAt(next) && _AycVenueA.principalAt(next) == 0;
    assert(_AycVenueA.withdrawCalls() > callsBefore && !emptied
        => watermark - _WaterfallMark.watermarkOf(_AycVenueA) == to_mathint(_AycVenueA.lastAsked()),
        "a pull lowers the venue's watermark by its whole ask");
}

// MV-RC-70: a payout can take a venue's unbooked gain out unbooked, its principal left.
rule rcMvAPayoutCanTakeAVenuesUnbookedGainOutUnbooked(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    requireVenueAHoldsAnUnbookedGain(stateA);
    mathint watermark = _WaterfallMark.watermarkOf(_AycVenueA);
    uint256 callsBefore = _AycVenueA.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    requireVenueAPaysExactlyItsAsk(stateA);
    uint256 next = mvVenueNextState(stateA);
    bool principalLeft = !_AycVenueA.refusesPrincipalAt(next) && _AycVenueA.principalAt(next) > 0;
    satisfy(_AycVenueA.withdrawCalls() > callsBefore && principalLeft
        && watermark - _WaterfallMark.watermarkOf(_AycVenueA) < to_mathint(_AycVenueA.lastAsked()),
        "a pull can lower the venue's watermark by less than its ask");
}
