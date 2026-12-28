// A mark keeps a silent second venue's watermark unless its principal reads zero. Own file: one rule.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_fixed_definitions.spec";

// MV-HL-274a: a mark moves a silent second venue's watermark only down, and only at zero principal.
// UNSAFE: the example has a venue's last-mark time at 0; we lose a real start
rule hlMvTheMarkKeepsASilentSecondVenuesWatermarkUnlessItsPrincipalReadsZero(env e, uint256 aU, uint256 tU) {
    setupMvVenueSliceFixed(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateB = _AycVenueB.stateCount();
    bool secondSilent = _AycVenueB.refusesValuationAt(stateB) || _AycVenueB.refusesPriceUpdatedAtAt(stateB);
    bool zeroPrincipal = MV_VENUE_B_ZERO_PRINCIPAL(stateB);
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueB);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueB);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && secondSilent && !zeroPrincipal => watermarkAfter == watermarkBefore,
        "a mark keeps a silent second venue at its watermark while its principal does not read zero");
    assert(twoStandIns && secondSilent && zeroPrincipal => watermarkAfter <= watermarkBefore,
        "a silent second venue reading zero principal counts at zero, so the mark only writes it down");
}
