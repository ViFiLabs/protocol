// What a payout's funding keeps when every venue pays exactly its ask. Own file: its conf seats the exact venues.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";
import "../setup/venues/MetaVifi_ayc_fund_exactly_paid_fact_definitions.spec";

// One stand-in listed, or both, the first of them first. The two are one code over free storage, so the other
// order adds no case.
function mvExactSliceListsOneOrTwoStandIns() returns bool {
    return _WaterfallMark.venueAt(0) == _AycVenueA
        && (_WaterfallMark.venueCount() == 1 || mvVenueSliceListsTheTwoStandIns());
}

// MV-HL-368: a payout's funding lowers the core's USDC plus watermarks at most by its charge.
// SCOPE: a venue pays its ask and consumes at most its counted value (BaseAYCAdapter.withdrawExact)
rule utMvAnExactlyPaidFundingKeepsUsdcAndWatermarksButItsCharge(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvExactSliceListsOneOrTwoStandIns(), "SCOPE: with no venue listed fund returns 0 and the payout fails");
    address token = _WaterfallMark.usdcToken();
    mathint heldBefore = balanceOfERC20CVL(token, _WaterfallMark);
    mathint marksBefore = _WaterfallMark.watermarkOf(_AycVenueA) + _WaterfallMark.watermarkOf(_AycVenueB);

    mathint charged = _WaterfallMark.fund(e, amount);

    mathint heldAfter = balanceOfERC20CVL(token, _WaterfallMark);
    mathint marksAfter = _WaterfallMark.watermarkOf(_AycVenueA) + _WaterfallMark.watermarkOf(_AycVenueB);
    assert(MV_FUND_KEEPS_USDC_AND_WATERMARKS(amount, heldBefore, marksBefore, heldAfter, marksAfter, charged),
        "the payout is held, and USDC plus watermarks fall by at most the charge");
}

// MV-RC-313: a payout from venues that pay exactly their ask can still be charged a loss.
rule rcMvAnExactlyPaidFundingCanBeCharged(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvExactSliceListsOneOrTwoStandIns(), "SCOPE: with no venue listed fund returns 0 and the payout fails");
    address token = _WaterfallMark.usdcToken();
    mathint heldBefore = balanceOfERC20CVL(token, _WaterfallMark);

    mathint charged = _WaterfallMark.fund(e, amount);

    satisfy(charged > 0 && heldBefore < to_mathint(amount) && _AycVenueA.lastDelivered() > 0,
        "a venue pays exactly its ask and the payout is charged a loss");
}
