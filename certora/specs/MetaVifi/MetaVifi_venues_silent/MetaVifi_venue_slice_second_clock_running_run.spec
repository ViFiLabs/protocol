// Entry file for a mark that clears the second venue's running clock, from one start. Own file: that start.

import "MetaVifi_venue_slice_second_clock.spec";
import "../setup/venues/MetaVifi_venue_slice_second_venue_back_start_definitions.spec";

// The slice's setup word for word, then two funded vaults, the second answering again a day after it went silent.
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
    mvSecondVenueBackStart(e);
}

// NOTE: The rule as written, over the setup above; the rule's own run file takes any start.
// NOTE: The float and the manager's fees are the rule's inputs; the start pins them where the mark sums the books.
use rule hlMvAMarkClearsATrustedSecondVenuesClock;
