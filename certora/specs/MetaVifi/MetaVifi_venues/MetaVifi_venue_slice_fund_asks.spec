// What a payout asks of the first venue. Own file: by topic only; it could join venue_slice.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// MV-HL-224: a payout's part ask of the first venue stays within shortfall, value and nonzero report.
// UNSAFE: the second ask, for the venue's whole value after a friction refusal, is not reached; we lose it
rule hlMvAPayoutAsksTheFirstVenueWithinItsShortfallValueAndReport(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    address token = _WaterfallMark.usdcToken();
    mathint idle = balanceOfERC20CVL(token, _WaterfallMark);
    uint256 stateA = _AycVenueA.stateCount();
    mathint value = _AycVenueA.valuationAt(stateA);
    mathint report = _AycVenueA.withdrawableAt(stateA);
    bool reportKnown = !_AycVenueA.refusesWithdrawableAt(stateA) && report > 0;
    uint256 callsBefore = _AycVenueA.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    mathint asked = _AycVenueA.lastAsked();
    assert(_AycVenueA.withdrawCalls() > callsBefore
        => asked <= amount - idle && asked <= value && (reportKnown => asked <= report),
        "the first venue's ask stays within the shortfall, its value and report");
}

// MV-RC-48: a payout can ask and be paid by a venue that reports nothing payable.
rule rcMvAPayoutCanDrawOnAVenueThatReportsNothingPayable(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    address token = _WaterfallMark.usdcToken();
    uint256 stateA = _AycVenueA.stateCount();
    bool reportsNothing = !_AycVenueA.refusesWithdrawableAt(stateA) && _AycVenueA.withdrawableAt(stateA) == 0;
    uint256 callsBefore = _AycVenueA.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    mathint idleAfter = balanceOfERC20CVL(token, _WaterfallMark);
    satisfy(reportsNothing && _AycVenueA.withdrawCalls() > callsBefore && idleAfter >= to_mathint(amount),
        "a zero report still lets the venue be asked and the payout met");
}
