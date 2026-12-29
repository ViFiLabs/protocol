// A yield mark and a trusted venue's freeze clock. Own file: its own definitions of the venues' reads.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_parts_definitions.spec";

// --- high_level ---

// MV-HL-275: a yield mark that reads a venue trusted leaves that venue's freeze clock at zero.
// UNSAFE: the example has a venue's last-mark time at 0; we lose a real start
rule hlMvAMarkClearsATrustedVenuesClock(env e, uint256 aU, uint256 tU) {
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
