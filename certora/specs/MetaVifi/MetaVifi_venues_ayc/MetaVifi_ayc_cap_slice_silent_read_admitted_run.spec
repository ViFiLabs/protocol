// Entry file for the silent venue rule over the AYC cap slice's admitted start. Own file: that premise.

import "MetaVifi_ayc_cap_slice_silent_read.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_silent_read_admitted_definitions.spec";

// The slice's setup word for word, then the scene's start and the read venue listed, so a counterexample does not
// start from a row no writer leaves or a read no code makes.
override function setupMvAycCapSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _AycSlice.usdcTokenOf();
    setupAycVenues(_AycSlice, token);
    require(token != _AycSlice, "SCOPE: USDC is a token of its own, not the core");
    requireAycSliceAdmittedStart(e);
    requireAycSliceReadVenueListed(_AycVenueA);
}

// NOTE: The rule as written, over the setup above.
use rule utMvASilentVenueCountsAtItsLastTrustedRead;
