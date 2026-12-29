// A mark stamps a silent venue's clock unless it reads zero principal. Own file: one rule.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_fixed_definitions.spec";

// MV-HL-253a: a mark stamps a silent venue's clock unless principal reads zero, returning rise plus credit.
// UNSAFE: only the first venue's clock is checked, and the gain with one currency
// UNSAFE: it borrows two marks, read, not run; one clears the watermark, neither runs a clock; we lose other cases
rule hlMvAMarkStampsASilentVenuesClockAndReturnsTheRiseAndTheCredit(env e, uint256 aU, uint256 tU) {
    setupMvVenueSliceFixed(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    bool oneCurrency = _WaterfallMark.currencyCount() == 1;
    uint256 stateA = _AycVenueA.stateCount();
    bool firstSilent = _AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesPriceUpdatedAtAt(stateA);
    bool zeroPrincipal = MV_VENUE_A_ZERO_PRINCIPAL(stateA);
    mathint clockBefore = ghostMvVenueSliceSilentSince256[_AycVenueA];
    mathint markABefore = _WaterfallMark.watermarkOf(_AycVenueA);
    mathint markBBefore = _WaterfallMark.watermarkOf(_AycVenueB);
    mathint pendingBefore = _WaterfallMark.pendingGainOf();

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    mathint clockAfter = ghostMvVenueSliceSilentSince256[_AycVenueA];
    mathint markAAfter = _WaterfallMark.watermarkOf(_AycVenueA);
    mathint markBAfter = _WaterfallMark.watermarkOf(_AycVenueB);
    mathint riseA = markAAfter > markABefore ? markAAfter - markABefore : 0;
    mathint riseB = markBAfter > markBBefore ? markBAfter - markBBefore : 0;
    mathint credited = pendingBefore - _WaterfallMark.pendingGainOf();

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && firstSilent && !zeroPrincipal
        => clockAfter == (clockBefore == 0 ? e.block.timestamp : clockBefore),
        "a mark stamps a silent venue's clock once and keeps it, while its principal does not read zero");
    assert(twoStandIns && firstSilent && zeroPrincipal => clockAfter == 0,
        "a silent venue reading zero principal counts as read, so the mark clears its clock");
    assert(twoStandIns && oneCurrency => y == riseA + riseB + credited,
        "the gain returned is the watermarks' rise plus the pending gain the mark credits");
}
