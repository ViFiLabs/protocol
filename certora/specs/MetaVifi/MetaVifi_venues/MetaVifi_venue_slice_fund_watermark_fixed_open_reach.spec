import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// The venue slice's payout on the fixed code: a pull from an open venue valued above its watermark, not emptied.

// --- reachability ---

// MV-RC-222: a payout can book all it takes from an open venue, part of it in the pending gain.
// NOTE: The pull is venue A's alone, the venue open and not emptied: the pending gain is one total for every venue.
rule rcMvAPayoutCanBookAnOpenVenuesPullWithPartInThePendingGain(env e, uint256 amount) {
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
    mathint pendingRise = _WaterfallMark.pendingGainOf(e) - pending;
    satisfy(_AycVenueA.withdrawCalls() > callsBefore && !emptied
        && watermark - _WaterfallMark.watermarkOf(_AycVenueA) + pendingRise == to_mathint(asked) && pendingRise > 0,
        "an open venue's pull can book its whole ask with part of it in the pending gain");
}
