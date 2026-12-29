// A mark beside a silent venue that still holds its principal, from one real start. Own file: that start.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_silent_venue_start_definitions.spec";

// --- reachability ---

// MV-RC-13: a yield mark can book one listed venue while another refuses its value read.
// NOTE: A venue that refuses its value read but answers a zero principal counts as empty, not as silent.
// NOTE: The start is one state with 1,000 USDC lost in the second venue. Its figures were worked out by hand from the
// code's arithmetic; no run plays the deposits and purchases that lead to them.
rule rcMvTheMarkCanBookOneVenueWhileAnotherIsSilent(env e, uint256 aU, uint256 tU) {
    setupMvSilentVenueBesideALoss(e, aU, tU);

    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueB);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueB);

    satisfy(watermarkAfter != watermarkBefore, "a mark can book one venue while another is silent");
}
