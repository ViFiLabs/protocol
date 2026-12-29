// A mark keeps a silent venue's watermark unless its principal reads zero. Own file: one rule.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_fixed_definitions.spec";

// MV-HL-155a: a mark moves a silent venue's watermark only down, and only at zero principal.
// UNSAFE: it borrows two marks, read, not run; one clears the watermark, neither runs a clock; we lose other cases
rule hlMvTheMarkKeepsASilentVenuesWatermarkUnlessItsPrincipalReadsZero(env e, uint256 aU, uint256 tU) {
    setupMvVenueSliceFixed(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateA = _AycVenueA.stateCount();
    bool firstSilent = _AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesPriceUpdatedAtAt(stateA);
    bool zeroPrincipal = MV_VENUE_A_ZERO_PRINCIPAL(stateA);
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueA);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueA);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && firstSilent && !zeroPrincipal => watermarkAfter == watermarkBefore,
        "a mark keeps a silent venue at its watermark while its principal does not read zero");
    assert(twoStandIns && firstSilent && zeroPrincipal => watermarkAfter <= watermarkBefore,
        "a silent venue reading zero principal counts at zero, so the mark only writes its watermark down");
}
