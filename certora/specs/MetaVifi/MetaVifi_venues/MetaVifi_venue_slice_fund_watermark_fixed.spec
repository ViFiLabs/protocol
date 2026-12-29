import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// --- high_level ---

// MV-HL-261a: a payout books an honest open venue's part pull as watermark fall or pending gain.
// NOTE: The pull is venue A's alone and the venue open: the pending gain is one total for every venue.
// NOTE: The run's own example asks no venue, the core holding 2^128 - 5 raw USDC. The rule on a payout past an open
// venue's watermark shows the real case: a pull of 260,500 USDC, 260,000 of it from the watermark and 500 pending.
rule hlMvAPayoutBooksAllAVenueConsumedInItsWatermarkOrThePendingGain(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesValuationAt(stateA) && !_AycVenueA.refusesWithdrawableAt(stateA),
        "SCOPE: venue A answers its value and report reads");
    require(_AycVenueA.valuationAt(stateA) > _WaterfallMark.watermarkOf(_AycVenueA),
        "SCOPE: venue A's value sits above its watermark, a gain no mark has booked");
    require(_WaterfallMark.exposureCapOf(e, _AycVenueA) != 0, "SCOPE: venue A open, its exposure cap above zero");
    mathint watermark = _WaterfallMark.watermarkOf(_AycVenueA);
    mathint pending = _WaterfallMark.pendingGainOf(e);
    uint256 callsBefore = _AycVenueA.withdrawCalls();
    uint256 bCallsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    uint256 asked = _AycVenueA.lastAsked();
    require(_AycVenueA.deliveredAt(stateA) == asked && _AycVenueA.consumedAt(stateA) == asked,
        "SCOPE: an honest venue A, which pays and reports consumed exactly what it is asked");
    require(_AycVenueB.withdrawCalls() == bCallsBefore, "SCOPE: a payout that pulls nothing from venue B");
    uint256 next = mvVenueNextState(stateA);
    bool emptied = !_AycVenueA.refusesPrincipalAt(next) && _AycVenueA.principalAt(next) == 0;
    assert(_AycVenueA.withdrawCalls() > callsBefore && !emptied
        => watermark - _WaterfallMark.watermarkOf(_AycVenueA) + _WaterfallMark.pendingGainOf(e) - pending
            == to_mathint(asked),
        "a pull books its whole ask in the watermark's fall and the pending gain");
}

// --- reachability ---

// MV-RC-70a: a payout can take a closed venue's unbooked gain out unbooked, its principal left.
rule rcMvAPayoutCanTakeAClosedVenuesGainOutUnbookedOnTheFix(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesValuationAt(stateA) && !_AycVenueA.refusesWithdrawableAt(stateA),
        "SCOPE: venue A answers its value and report reads");
    require(_AycVenueA.valuationAt(stateA) > _WaterfallMark.watermarkOf(_AycVenueA),
        "SCOPE: venue A's value sits above its watermark, a gain no mark has booked");
    require(_WaterfallMark.exposureCapOf(e, _AycVenueA) == 0, "SCOPE: venue A closed, its exposure cap at zero");
    mathint watermark = _WaterfallMark.watermarkOf(_AycVenueA);
    mathint pending = _WaterfallMark.pendingGainOf(e);
    uint256 callsBefore = _AycVenueA.withdrawCalls();
    uint256 bCallsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    uint256 asked = _AycVenueA.lastAsked();
    require(_AycVenueA.deliveredAt(stateA) == asked && _AycVenueA.consumedAt(stateA) == asked,
        "SCOPE: an honest venue A, which pays and reports consumed exactly what it is asked");
    require(_AycVenueB.withdrawCalls() == bCallsBefore, "SCOPE: a payout that pulls nothing from venue B");
    uint256 next = mvVenueNextState(stateA);
    bool principalLeft = !_AycVenueA.refusesPrincipalAt(next) && _AycVenueA.principalAt(next) > 0;
    satisfy(_AycVenueA.withdrawCalls() > callsBefore && principalLeft
        && watermark - _WaterfallMark.watermarkOf(_AycVenueA) + _WaterfallMark.pendingGainOf(e) - pending
            < to_mathint(asked),
        "a closed venue's pull can book less than its ask");
}
