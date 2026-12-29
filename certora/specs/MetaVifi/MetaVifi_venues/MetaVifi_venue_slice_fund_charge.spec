// What a payout's venue funding returns. Own file: its two pairs of hooks record every pull's charge.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// A stand-in reads what a pull consumes from consumedAt and then writes the pull to lastAsked. A refused pull
// reverts inside the venue, and these ghosts, not persistent, revert with it.
ghost mathint ghostMvFundConsumedA;
ghost mathint ghostMvFundConsumedB;

// The sum of the paid pulls' charges: what each consumed above what it was asked.
ghost mathint ghostMvFundCharge;

hook Sload uint256 consumed _AycVenueA.consumedAt[KEY uint256 s] {
    ghostMvFundConsumedA = consumed;
}

hook Sload uint256 consumed _AycVenueB.consumedAt[KEY uint256 s] {
    ghostMvFundConsumedB = consumed;
}

hook Sstore _AycVenueA.lastAsked uint256 asked {
    ghostMvFundCharge = ghostMvFundCharge
        + (ghostMvFundConsumedA > to_mathint(asked) ? ghostMvFundConsumedA - asked : 0);
}

hook Sstore _AycVenueB.lastAsked uint256 asked {
    ghostMvFundCharge = ghostMvFundCharge
        + (ghostMvFundConsumedB > to_mathint(asked) ? ghostMvFundConsumedB - asked : 0);
}

// One stand-in listed, or both, the first of them first. The two are one code over free storage, so the other
// order adds no case.
function mvVenueSliceListsOneOrTwoStandIns() returns bool {
    return _WaterfallMark.venueAt(0) == _AycVenueA
        && (_WaterfallMark.venueCount() == 1 || mvVenueSliceListsTheTwoStandIns());
}

// MV-HL-365: a payout's venue funding covers the amount and returns exactly what its pulls lost.
// UNSAFE: the second ask, for the venue's whole value after a friction refusal, is not reached; we lose it
rule utMvAPayoutsFundingCoversTheAmountAndReturnsWhatItsPullsLost(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsOneOrTwoStandIns(), "SCOPE: with no venue listed fund returns 0 and the payout fails");
    require(ghostMvFundCharge == 0, "SAFE: the call's record of charges starts empty");

    mathint charged = _WaterfallMark.fund(e, amount);

    assert(charged == ghostMvFundCharge, "the funding returns the sum its paid pulls charged");
    assert(balanceOfERC20CVL(_WaterfallMark.usdcToken(), _WaterfallMark) >= amount,
        "the funding returns only once the core holds the payout");
}

// MV-RC-290: a payout drawn from the venues can lose some USDC on the way.
rule rcMvAPayoutsFundingCanBeCharged(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsOneOrTwoStandIns(), "SCOPE: with no venue listed fund returns 0 and the payout fails");
    require(ghostMvFundCharge == 0, "SAFE: the call's record of charges starts empty");

    mathint charged = _WaterfallMark.fund(e, amount);

    satisfy(charged > 0 && ghostMvFundCharge > 0, "a payout can be charged a venue loss");
}
