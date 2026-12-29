// A payout whose first venue pays and returns no data. Own file: its first rule is expected to fail.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_short_withdrawal_definitions.spec";

// --- reverts ---

// MV-RV-273: a payout is never stopped by a venue whose withdrawal returns under 32 bytes.
// NOTE: The start is inside a sale, its books already lowered. Those books were worked out by hand; no run plays the
// sale's steps before the payout.
// UNSAFE: two venues, the first paying without return data, and one payout of 100,000 USDC.
rule rvMvAShortWithdrawalAnswerNeverStopsAPayout(env e) {
    setupMvShortWithdrawalExample(e);
    mvFirstVenuePaysAndAnswersNothing(e);

    _WaterfallMark.fund@withrevert(e, MV_SHORT_WITHDRAWAL_PAYOUT());

    assert(!lastReverted, "a payout the idle USDC and the second venue cover goes through");
}

// --- reachability ---

// MV-RC-304: a payout completes from the second venue when the first one refuses to pay.
// NOTE: The start of the rule above word for word; the first venue reverts instead of paying and returning no data.
rule rcMvAPayoutCompletesFromTheSecondVenueWhenTheFirstRefuses(env e) {
    setupMvShortWithdrawalExample(e);
    mvFirstVenueRefusesItsWithdrawal();
    mathint paidByA = _AycVenueA.withdrawCalls();
    mathint paidByB = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, MV_SHORT_WITHDRAWAL_PAYOUT());

    satisfy(balanceOfERC20CVL(_WaterfallMark.usdcToken(), _WaterfallMark) == MV_SHORT_WITHDRAWAL_PAYOUT()
        && _AycVenueA.withdrawCalls() == paidByA && _AycVenueB.withdrawCalls() == paidByB + 1
        && _AycVenueB.lastAsked() == 90000000000,
        "the second venue pays the 90,000 USDC the first one refused, and the payout is covered");
}
