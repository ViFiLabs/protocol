// Entry file for a mark that clears a trusted venue's running clock, from one start. Own file: that start.

import "MetaVifi_venue_slice_mark_parts.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_two_venues_point_definitions.spec";

// The slice's setup word for word, then two listed venues, the first answering again a day after it went silent.
override function setupMvVenueSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _WaterfallMark.usdcToken();
    setupAycVenues(_WaterfallMark, token);
    require(token != _WaterfallMark, "SCOPE: USDC is a token of its own, not the core");
    // The USDC's address is free apart from the scene's other contracts; the stub sits there for fund's reads.
    require(token == _AycUsdcStub, "SAFE: the USDC sits at its balance stub");
    mvTwoVenuesAsListed(e);
    mvTwoVenuesBooks();
    mvTwoVenuesFirstAnswers(e);
    mvTwoVenuesFirstClockRuns(e);
    mvTwoVenuesSecondAnswers(e);
}

// The first venue's clock before the mark: running, so the mark has something to clear.
function mvTwoVenuesFirstClockRuns(env e) {
    require(ghostMvVenueSliceSilentSince256[_AycVenueA] == e.block.timestamp - 86400,
        "SCOPE: the first venue's clock runs since the mark of the day before, which found it silent");
}

// The second venue answers every read too, at its watermark, its price relayed three days ago.
function mvTwoVenuesSecondAnswers(env e) {
    uint256 s = _AycVenueB.stateCount();
    require(_WaterfallMark.watermarkOf(_AycVenueB) == MV_TWO_VENUES_WATERMARK(),
        "SCOPE: the second venue last marked at 400,000 USDC");
    require(!_AycVenueB.refusesValuationAt(s) && _AycVenueB.valuationAt(s) == MV_TWO_VENUES_WATERMARK(),
        "SCOPE: the second venue answers its value read with its watermark, no gain and no loss");
    require(!_AycVenueB.refusesPriceUpdatedAtAt(s) && _AycVenueB.priceUpdatedAtAt(s) == e.block.timestamp - 259200,
        "SCOPE: the second venue's price was relayed three days before the mark");
    require(!_AycVenueB.refusesPrincipalAt(s) && _AycVenueB.principalAt(s) == MV_TWO_VENUES_WATERMARK(),
        "SCOPE: the second venue answers its principal read, 400,000 USDC put in");
    require(ghostMvVenueSliceSilentSince256[_AycVenueB] == 0, "SCOPE: the second venue's clock does not run");
}

// NOTE: The rule as written, over the setup above; the rule's own run file takes any start.
// NOTE: The example's float, vault claim and last-mark times are free, so the start may not be real in those.
use rule hlMvAMarkClearsATrustedVenuesClock;
