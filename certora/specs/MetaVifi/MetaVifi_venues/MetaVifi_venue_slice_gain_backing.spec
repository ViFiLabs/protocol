// With the first venue silent, when a mark books a gain. Own file: by topic only; it could join venue_slice.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// MV-UT-61: with the first venue silent, a mark books no gain unless what it read tops float and manager fees.
rule utMvASilentVenueFundsNoGainOnAnotherVenue(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateA = _AycVenueA.stateCount();
    bool firstSilent = _AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesPriceUpdatedAtAt(stateA);
    uint256 stateB = _AycVenueB.stateCount();
    mathint secondValue = _AycVenueB.valuationAt(stateB);
    mathint idle = balanceOfERC20CVL(_WaterfallMark.usdcToken(), _WaterfallMark);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && firstSilent && idle + secondValue <= aU + tU => y == 0,
        "a silent first venue's held value funds no gain on the second venue");
}
