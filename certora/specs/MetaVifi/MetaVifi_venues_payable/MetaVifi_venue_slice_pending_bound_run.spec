// Entry file for the venue rules, the paid-out gain bounded. Own file: each run verifies one entry file.

import "../MetaVifi_venues/MetaVifi_venue_slice.spec";
import "../setup/venues/MetaVifi_venue_slice_fixed_definitions.spec";

// The venue slice's setup for the re-run below, with the fixed registry's paid-out gain bounded as token amounts are.
override function setupMvVenueSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _WaterfallMark.usdcToken();
    setupAycVenues(_WaterfallMark, token);
    require(token != _WaterfallMark, "SCOPE: USDC is a token of its own, not the core");
    // The USDC's address is free apart from the scene's other contracts; the stub sits there for fund's reads.
    require(token == _AycUsdcStub, "SAFE: the USDC sits at its balance stub");
    require(_WaterfallMark.pendingGainOf() <= max_uint128,
        "SAFE: the paid-out gain sums USDC that left the venues, far below the 2^128 token amounts are held to");
}

// Runs the payout rule as written, over the setup above with the paid-out gain bounded.
use rule rvMvFundSkipsAVenueThatRefusesToPay;
