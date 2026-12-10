// What a yield mark does to the watermarks, and how a payout is funded. Own file: by topic only; others import it.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// --- unit_tests ---

// MV-UT-08: a yield mark keeps a listed venue's watermark when the venue fails its value or price-time read.
rule utMvTheMarkKeepsASilentVenuesWatermark(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateA = _AycVenueA.stateCount();
    bool firstSilent = _AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesPriceUpdatedAtAt(stateA);
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueA);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueA);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && firstSilent => watermarkAfter == watermarkBefore,
        "a mark keeps a silent venue at its watermark");
}

// MV-UT-09: a yield mark raises a venue's watermark no higher than the value it read, over distinct currencies.
// NOTE: Proved per venue step (gain step at loop bound 2), the whole mark by the loop's structure, checked by script.
// PROVED: utMvTheLossStepNeverRaisesAWatermark, utMvTheGainStepRaisesAWatermarkNoHigherThanTheValueRead
rule utMvTheMarkRaisesAWatermarkNoHigherThanTheValueRead(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    bool idsDistinct = mvVenueSliceIdsDistinct();
    uint256 stateA = _AycVenueA.stateCount();
    uint256 valueRead = _AycVenueA.valuationAt(stateA);
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueA);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueA);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && idsDistinct && watermarkAfter > watermarkBefore => watermarkAfter <= valueRead,
        "a mark raises a watermark no higher than the value it read");
}

// --- reachability ---

// MV-RC-11: a payout can be funded by the second venue after the first answers its value and refuses to pay.
rule rcMvFundCanDrawOnTheSecondVenueAfterTheFirstRefusesToPay(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesValuationAt(stateA) && _AycVenueA.valuationAt(stateA) > 0
        && _AycVenueA.refusesWithdrawAt(stateA),
        "SCOPE: the first venue answers a value and refuses to pay");

    address token = _WaterfallMark.usdcToken();
    uint256 secondCallsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    mathint idleAfter = balanceOfERC20CVL(token, _WaterfallMark);
    uint256 secondCallsAfter = _AycVenueB.withdrawCalls();

    satisfy(secondCallsAfter > secondCallsBefore && idleAfter >= to_mathint(amount),
        "a payout can be funded past a venue that refuses to pay");
}

// MV-RC-12: a payout can be funded by the second venue after the first refuses its value read.
rule rcMvFundCanDrawOnTheSecondVenueAfterTheFirstIsSilent(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    require(_AycVenueA.refusesValuationAt(stateA), "SCOPE: the first venue refuses its value read");

    address token = _WaterfallMark.usdcToken();
    uint256 secondCallsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    mathint idleAfter = balanceOfERC20CVL(token, _WaterfallMark);
    uint256 secondCallsAfter = _AycVenueB.withdrawCalls();

    satisfy(secondCallsAfter > secondCallsBefore && idleAfter >= to_mathint(amount),
        "a payout can be funded past a silent venue");
}

// MV-RC-13: a yield mark can book one listed venue while another refuses its value read.
rule rcMvTheMarkCanBookOneVenueWhileAnotherIsSilent(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    require(_AycVenueA.refusesValuationAt(stateA), "SCOPE: the first venue refuses its value read");

    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueB);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueB);

    satisfy(watermarkAfter != watermarkBefore, "a mark can book one venue while another is silent");
}

// --- reverts ---

// MV-RV-02: a payout skips a venue whose value read or withdrawal fails and draws on the next one that can pay.
rule rvMvFundSkipsAVenueThatRefusesToPay(env e, uint256 amount) {
    setupMvVenueSlice(e);

    address token = _WaterfallMark.usdcToken();
    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateA = _AycVenueA.stateCount();
    bool firstRefuses = _AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesWithdrawAt(stateA);
    uint256 stateB = _AycVenueB.stateCount();
    mathint idle = balanceOfERC20CVL(token, _WaterfallMark);
    mathint delivered = _AycVenueB.deliveredAt(stateB);
    mathint heldBySecond = balanceOfERC20CVL(token, _AycVenueB);
    bool principalReadSkippedOrAnswered = _AycVenueB.consumedAt(stateB) >= _WaterfallMark.watermarkOf(_AycVenueB)
        || !_AycVenueB.refusesPrincipalAt(mvVenueNextState(stateB));
    bool secondPays = !_AycVenueB.refusesValuationAt(stateB) && _AycVenueB.valuationAt(stateB) > 0
        && !_AycVenueB.refusesWithdrawAt(stateB)
        && heldBySecond >= delivered && idle + delivered >= to_mathint(amount)
        && principalReadSkippedOrAnswered;

    _WaterfallMark.fund@withrevert(e, amount);
    bool refused = lastReverted;

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(e.msg.value == 0 && twoStandIns && firstRefuses && secondPays => !refused,
        "a payout skips a venue that refuses and draws on the next one");
}

// MV-RV-03: a payout refuses as a whole when a venue pays and then fails its principal read.
rule rvMvFundRefusesWhenAPayingVenueRefusesItsPrincipalRead(env e, uint256 amount) {
    setupMvVenueSlice(e);

    address token = _WaterfallMark.usdcToken();
    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateA = _AycVenueA.stateCount();
    mathint idle = balanceOfERC20CVL(token, _WaterfallMark);
    mathint delivered = _AycVenueA.deliveredAt(stateA);
    mathint heldByFirst = balanceOfERC20CVL(token, _AycVenueA);
    bool firstPaysThenRefusesItsPrincipal = !_AycVenueA.refusesValuationAt(stateA)
        && _AycVenueA.valuationAt(stateA) > 0
        && !_AycVenueA.refusesWithdrawAt(stateA) && heldByFirst >= delivered
        && idle < to_mathint(amount)
        && _AycVenueA.consumedAt(stateA) < _WaterfallMark.watermarkOf(_AycVenueA)
        && _AycVenueA.refusesPrincipalAt(mvVenueNextState(stateA));

    _WaterfallMark.fund@withrevert(e, amount);
    bool refused = lastReverted;

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && firstPaysThenRefusesItsPrincipal => refused,
        "a venue that pays and then refuses its principal read stops the payout");
}
