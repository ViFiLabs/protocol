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
    // The caps' writers: listAdapter and stepAdapterCap after _requireGasCaps; delistAdapter deletes with the listing.
    require(currentContract.ayc.params[_AycVenueA].readGas >= 50000
        && currentContract.ayc.params[_AycVenueA].readGas <= 1200000
        && currentContract.ayc.params[_AycVenueA].writeGas >= 150000
        && currentContract.ayc.params[_AycVenueA].writeGas <= 3000000
        && currentContract.ayc.params[_AycVenueB].readGas >= 50000
        && currentContract.ayc.params[_AycVenueB].readGas <= 1200000
        && currentContract.ayc.params[_AycVenueB].writeGas >= 150000
        && currentContract.ayc.params[_AycVenueB].writeGas <= 3000000,
        "SAFE: a listed venue's caps passed _requireGasCaps, read 50,000-1,200,000 and write 150,000-3,000,000");
    require(_WaterfallMark.pendingGainOf() <= max_uint128,
        "SAFE: the paid-out gain sums USDC that left the venues, far below the 2^128 token amounts are held to");
}

// Runs the payout rule as written, and the revert rule of each of its conditions, over the setup above with the
// paid-out gain bounded.
use rule rvMvFundSkipsAVenueThatRefusesToPay;
use rule rvMvFundRefusesWhenTheSecondVenueHoldsLessThanItDelivers;
use rule rvMvFundRefusesWhenIdleAndTheSecondVenueFallShort;
use rule rvMvFundRefusesWhenTheGasMissesAVenuesAsk;
