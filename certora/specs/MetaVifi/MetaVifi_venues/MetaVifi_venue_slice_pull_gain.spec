// Whether a payout books all an open venue pays, the part above the value it consumed too. Own file: by topic only.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// The code's bound on a pull's withdrawal friction (AYC_WITHDRAW_FRICTION_MAX), read from the source.
using AycWithdrawFrictionReader as _AycFriction;

methods {
    function _AycFriction.withdrawFrictionMax() external returns (uint256) envfree;
}

// --- unit_tests ---

// MV-UT-202: a payout books every unit an open venue pays, as the fall of its watermark or as pending gain.
// NOTE: The venue pays what it is asked and reports consumed the fall of its own value, which may be less.
rule utMvAPayoutBooksAllAnOpenVenuePays(env e, uint256 amount) {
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

    _WaterfallMark.fund(e, amount);

    mathint asked = _AycVenueA.lastAsked();
    bool onePullOfA = _AycVenueA.withdrawCalls() == callsBefore + 1 && _AycVenueB.withdrawCalls() == bCallsBefore;
    bool paysTheAsk = delivered == asked && consumed <= asked && consumed == valueBefore - valueAfter;
    assert(onePullOfA && paysTheAsk
        => watermark - _WaterfallMark.watermarkOf(_AycVenueA) + _WaterfallMark.pendingGainOf(e) - pending >= asked,
        "every unit an open venue pays is booked as its watermark's fall or as pending gain");
}

// MV-UT-202a: a payout from one open venue alone books its pay less friction as watermark fall or pending gain.
// NOTE: The friction is the code's AYC_WITHDRAW_FRICTION_MAX, one rounding unit plus one raw unit: AycLib._settlePull
// books a pull's excess over the value it consumed only when the excess is above that bound, so an excess up to it is
// booked nowhere.
rule utMvAPayoutBooksAllAnOpenVenuePaysButTheFriction(env e, uint256 amount) {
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

// MV-RC-234: a pull that empties an open venue books what it paid and none of the yield left in it.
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

// MV-RC-234a: a payout can empty an open venue with one pull that pays the venue's whole value.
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
