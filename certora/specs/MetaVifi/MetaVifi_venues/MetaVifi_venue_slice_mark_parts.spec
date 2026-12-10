// A yield mark and the second venue's watermark and freeze clock. Own file: its own definitions of the venues' reads.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_parts_definitions.spec";

// --- unit_tests ---

// MV-UT-169: a yield mark keeps the second venue's watermark when that venue fails its value or price-time read.
rule utMvTheMarkKeepsASilentSecondVenuesWatermark(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateB = _AycVenueB.stateCount();
    bool secondSilent = _AycVenueB.refusesValuationAt(stateB) || _AycVenueB.refusesPriceUpdatedAtAt(stateB);
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueB);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueB);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && secondSilent => watermarkAfter == watermarkBefore,
        "a mark keeps a silent second venue at its watermark");
}

// MV-UT-170: a yield mark that reads a venue trusted leaves that venue's freeze clock at zero.
rule utMvAMarkClearsATrustedVenuesClock(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateA = _AycVenueA.stateCount();
    bool firstTrusted = mvVenueSliceFirstReadsTrusted(e, stateA);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && firstTrusted => ghostMvVenueSliceSilentSince256[_AycVenueA] == 0,
        "a mark that reads a venue trusted clears its clock");
}
