// Whether a payout refuses while the venues can pay it. Own file: its own venues that answer every read.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";
import "../setup/venues/MetaVifi_venue_slice_payable_definitions.spec";

// Every read of the two venues answers, each holds what it can pay, and a nonzero report is exactly the payable; the
// sum is the idle USDC plus each venue at most its payable and its value, the most fund can ask of it.
function requireTwoPayableVenues() returns mathint {
    address token = _WaterfallMark.usdcToken();
    uint256 sA = _AycVenueCapA.stateCount();
    uint256 sB = _AycVenueCapB.stateCount();
    require(!_AycVenueCapA.refusesValuationAt(sA) && !_AycVenueCapA.refusesWithdrawableAt(sA)
        && !_AycVenueCapA.refusesPrincipalAt(mvVenueNextState(sA)) && !_AycVenueCapB.refusesValuationAt(sB)
        && !_AycVenueCapB.refusesWithdrawableAt(sB) && !_AycVenueCapB.refusesPrincipalAt(mvVenueNextState(sB)),
        "SCOPE: every value, report and principal read of the two venues answers");
    mathint payA = _AycVenueCapA.payableAt(sA);
    mathint payB = _AycVenueCapB.payableAt(sB);
    require(to_mathint(balanceOfERC20CVL(token, _AycVenueCapA)) >= payA
        && to_mathint(balanceOfERC20CVL(token, _AycVenueCapB)) >= payB,
        "SCOPE: each venue holds the USDC it can pay");
    mathint reportA = _AycVenueCapA.withdrawableAt(sA);
    mathint reportB = _AycVenueCapB.withdrawableAt(sB);
    require((reportA == 0 || reportA == payA) && (reportB == 0 || reportB == payB),
        "SCOPE: a venue whose report is not zero reports exactly its payable");
    mathint liveA = _AycVenueCapA.valuationAt(sA);
    mathint liveB = _AycVenueCapB.valuationAt(sB);
    return balanceOfERC20CVL(token, _WaterfallMark) + (payA < liveA ? payA : liveA) + (payB < liveB ? payB : liveB);
}

// MV-RV-155: a payout never refuses while the idle USDC and the venues' payable amounts cover it.
rule rvMvAPayoutNeverRefusesWhileTheVenuesCanPayIt(env e, uint256 amount) {
    setupMvVenueSlicePayable(e);
    require(mvVenueSliceListsTheTwoCapacityVenues(), "SCOPE: the registry lists the two capacity venues");
    mathint cover = requireTwoPayableVenues();
    require(e.msg.value == 0, "SCOPE: fund is a library call of the core; its harness wrapper takes no ether");
    require(MV_IDLE_AND_VENUES_COVER_THE_PAYOUT(cover, amount));

    _WaterfallMark.fund@withrevert(e, amount);

    assert(!lastReverted, "a payout the idle USDC and the venues can pay goes through");
}

// MV-RV-155b: a payout refuses when the idle USDC and both venues' payable fall short.
rule rvMvAPayoutRefusesWhenTheVenuesCannotCoverIt(env e, uint256 amount) {
    setupMvVenueSlicePayable(e);
    require(mvVenueSliceListsTheTwoCapacityVenues(), "SCOPE: the registry lists the two capacity venues");
    mathint cover = requireTwoPayableVenues();
    require(e.msg.value == 0, "SCOPE: fund is a library call of the core; its harness wrapper takes no ether");
    require(!MV_IDLE_AND_VENUES_COVER_THE_PAYOUT(cover, amount));

    _WaterfallMark.fund@withrevert(e, amount);

    assert(lastReverted, "a payout the idle USDC and the venues cannot pay refuses");
}

// MV-RC-71: a payout can refuse while the venues together can pay it.
rule rcMvAPayoutCanRefuseWhileTheVenuesCanPayIt(env e, uint256 amount) {
    setupMvVenueSlicePayable(e);
    require(mvVenueSliceListsTheTwoCapacityVenues(), "SCOPE: the registry lists the two capacity venues");
    mathint cover = requireTwoPayableVenues();

    _WaterfallMark.fund@withrevert(e, amount);
    bool refused = lastReverted;

    satisfy(e.msg.value == 0 && cover >= to_mathint(amount) && refused,
        "a payout the venues could cover can still refuse");
}
