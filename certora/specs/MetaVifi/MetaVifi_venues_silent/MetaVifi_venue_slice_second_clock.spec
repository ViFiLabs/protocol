// A yield mark and the second venue's freeze clock. Own file: the mark parts scene, read for the second stand-in.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_second_clock_definitions.spec";

// --- unit_tests ---

// MV-UT-249: a yield mark that reads the second venue trusted leaves that venue's freeze clock at zero.
rule utMvAMarkClearsATrustedSecondVenuesClock(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateB = _AycVenueB.stateCount();
    bool secondTrusted = mvVenueSliceSecondReadsTrusted(e, stateB);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && secondTrusted => ghostMvVenueSliceSilentSince256[_AycVenueB] == 0,
        "a mark that reads the second venue trusted clears its clock");
}
