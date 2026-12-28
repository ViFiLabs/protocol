// A payout that two venues reporting zero can pay only together. Own file: its first rule is expected to fail.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_payable_zero_reports_definitions.spec";

// --- reverts ---

// MV-RV-155a: a payout never refuses when two venues can pay it only together.
// UNSAFE: two venues that report zero, 10,000 USDC idle and one payout of 230,000 USDC.
rule rvMvAPayoutNeverRefusesWhileTheVenuesCanPayItOnlyTogether(env e) {
    setupMvOnlyTogetherExample(e);
    mathint together = balanceOfERC20CVL(_WaterfallMark.usdcToken(), _WaterfallMark)
        + _AycVenueA.payableAt(_AycVenueA.stateCount()) + _AycVenueB.payableAt(_AycVenueB.stateCount());

    _WaterfallMark.fund@withrevert(e, MV_ONLY_TOGETHER_PAYOUT());

    assert(lastReverted => together < to_mathint(MV_ONLY_TOGETHER_PAYOUT()),
        "a payout the idle USDC and the two venues can pay together goes through");
}

// --- reachability ---

// MV-RC-298: two venues that both report zero can still pay a payout in two steps.
// NOTE: The first step asks for 140,000 USDC and the second for the whole payout. The paid USDC stays in this scene, so
// the second step asks the venues for the 90,000 USDC that are left.
rule rcMvTwoVenuesReportingZeroCanPayAPayoutInTwoSteps(env e) {
    setupMvOnlyTogetherExample(e);
    mvOnlyTogetherFirstVenueHasPaid();
    mathint paidByA = _AycVenueA.withdrawCalls();
    mathint paidByB = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, 140000000000);
    _WaterfallMark.fund(e, MV_ONLY_TOGETHER_PAYOUT());

    satisfy(balanceOfERC20CVL(_WaterfallMark.usdcToken(), _WaterfallMark) == MV_ONLY_TOGETHER_PAYOUT()
        && _AycVenueA.withdrawCalls() == paidByA + 1 && _AycVenueA.lastAsked() == 130000000000
        && _AycVenueB.withdrawCalls() == paidByB + 1 && _AycVenueB.lastAsked() == 90000000000,
        "the first venue pays 130,000 USDC and the second 90,000, and the payout is covered");
}
