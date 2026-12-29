// What a payout books of an open venue's pay, the part above the value it consumed too. Own file: by topic only.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// The code's bound on a pull's withdrawal friction (AYC_WITHDRAW_FRICTION_MAX), read from the source.
using AycWithdrawFrictionReader as _AycFriction;

methods {
    function _AycFriction.withdrawFrictionMax() external returns (uint256) envfree;
}

// --- high_level ---

// MV-HL-284a: a payout books an open venue's pay, less friction, as watermark fall or pending gain.
// NOTE: The friction is the code's AYC_WITHDRAW_FRICTION_MAX, one rounding unit plus one raw unit: AycLib._settlePull
// books a pull's excess over the value it consumed only when the excess is above that bound, so an excess up to it is
// booked nowhere.
rule hlMvAPayoutBooksAllAnOpenVenuePaysButTheFriction(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    require(_WaterfallMark.exposureCapOf(e, _AycVenueA) != 0, "SCOPE: venue A open, its exposure cap above zero");
    uint256 stateA = _AycVenueA.stateCount();
    mathint valueBefore = _AycVenueA.valuationAt(stateA);
    mathint valueAfter = _AycVenueA.valuationAt(mvVenueNextState(stateA));
    mathint delivered = _AycVenueA.deliveredAt(stateA);
    mathint consumed = _AycVenueA.consumedAt(stateA);
    mathint watermark = _WaterfallMark.watermarkOf(_AycVenueA);
    mathint pending = _WaterfallMark.pendingGainOf(e);
    uint256 callsBefore = _AycVenueA.withdrawCalls();
    uint256 bCallsBefore = _AycVenueB.withdrawCalls();
    mathint friction = _AycFriction.withdrawFrictionMax();

    _WaterfallMark.fund(e, amount);

    mathint asked = _AycVenueA.lastAsked();
    bool onePullOfA = _AycVenueA.withdrawCalls() == callsBefore + 1 && _AycVenueB.withdrawCalls() == bCallsBefore;
    bool paysTheAsk = delivered == asked && consumed <= asked && consumed == valueBefore - valueAfter;
    assert(onePullOfA && paysTheAsk
        => watermark - _WaterfallMark.watermarkOf(_AycVenueA) + _WaterfallMark.pendingGainOf(e) - pending
            >= asked - friction,
        "an open venue's pay, but the friction, is booked as watermark fall or pending gain");
}

// --- reachability ---

// MV-RC-234: a pull emptying an open venue can book only its pay, not leftover yield.
// NOTE: The USDC the stand-in keeps once its value reads zero is the yield its vault recognised inside the withdrawal;
// AycLib._settlePull books a pull that empties the venue only up to the amount paid.
rule rcMvAPullThatEmptiesAVenueBooksNoneOfTheYieldLeftInIt(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    require(_WaterfallMark.exposureCapOf(e, _AycVenueA) != 0, "SCOPE: venue A open, its exposure cap above zero");
    address token = _WaterfallMark.usdcToken();
    uint256 stateA = _AycVenueA.stateCount();
    mathint valueBefore = _AycVenueA.valuationAt(stateA);
    mathint valueAfter = _AycVenueA.valuationAt(mvVenueNextState(stateA));
    mathint delivered = _AycVenueA.deliveredAt(stateA);
    mathint consumed = _AycVenueA.consumedAt(stateA);
    mathint watermark = _WaterfallMark.watermarkOf(_AycVenueA);
    mathint pending = _WaterfallMark.pendingGainOf(e);
    uint256 callsBefore = _AycVenueA.withdrawCalls();
    uint256 bCallsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    mathint asked = _AycVenueA.lastAsked();
    bool onePullOfA = _AycVenueA.withdrawCalls() == callsBefore + 1 && _AycVenueB.withdrawCalls() == bCallsBefore;
    bool emptiesA = asked == valueBefore && delivered == asked && consumed == asked && valueAfter == 0;
    mathint booked = watermark - _WaterfallMark.watermarkOf(_AycVenueA) + _WaterfallMark.pendingGainOf(e) - pending;
    satisfy(onePullOfA && emptiesA && balanceOfERC20CVL(token, _AycVenueA) > 0 && booked == asked,
        "the books take exactly the paid amount while the emptied venue still holds USDC");
}

// MV-RC-234a: one pull can pay out an open venue's whole value and empty it.
// NOTE: The reach above without its booking, so that an UNSAT there reads the booking, not a pull that never runs.
rule rcMvAPayoutCanEmptyAnOpenVenueWithOnePull(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    require(_WaterfallMark.exposureCapOf(e, _AycVenueA) != 0, "SCOPE: venue A open, its exposure cap above zero");
    uint256 stateA = _AycVenueA.stateCount();
    mathint valueBefore = _AycVenueA.valuationAt(stateA);
    mathint valueAfter = _AycVenueA.valuationAt(mvVenueNextState(stateA));
    mathint delivered = _AycVenueA.deliveredAt(stateA);
    mathint consumed = _AycVenueA.consumedAt(stateA);
    uint256 callsBefore = _AycVenueA.withdrawCalls();
    uint256 bCallsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    mathint asked = _AycVenueA.lastAsked();
    bool onePullOfA = _AycVenueA.withdrawCalls() == callsBefore + 1 && _AycVenueB.withdrawCalls() == bCallsBefore;
    bool emptiesA = asked == valueBefore && delivered == asked && consumed == asked && valueAfter == 0;
    satisfy(onePullOfA && emptiesA, "one pull of the first venue takes its whole value and the payout completes");
}
