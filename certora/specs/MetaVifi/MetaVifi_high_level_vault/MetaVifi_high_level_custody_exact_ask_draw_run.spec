// Entry file for a float draw that one venue pays exactly, from one start. Own file: that start.

import "MetaVifi_high_level_custody_exact_ask.spec";
import "../setup/venues/MetaVifi_one_venue_point_definitions.spec";

// The rule's setup word for word, then the proved valid state and a settled claim larger than the idle USDC.
override function setupCustodySlackStep(env e, env eFunc) {
    SETUP_MV(e, eFunc);
    requireInvariant listVenuesAreListed(e);
    requireInvariant listedVenueInList(e);
    requireInvariant unlistedVenueHasNoWatermark(e);
    requireInvariant venueListUnique(e);
    requireInvariant custodySlackNonNegative(e);
    requireMetaVifiInvariants(e);
    mvOneVenueCurrency(e);
    mvOneVenueAsListed(e);
    mvVenueDrawBooks();
    mvVenueDrawVenue(e);
    require(eFunc.msg.sender == ghostMvVault && eFunc.msg.value == 0, "SCOPE: the core's vault draws");
}

// The venues' value as the draw's loss check reads it: the one listed venue's own answer, not a free number.
override function libWaterfallVenueValueCVL() returns uint256 {
    return _AycVenueA.valuationAt(_AycVenueA.stateCount());
}

// The rule's own check, then the draw this run is about: one that asks the venue for the claim's shortfall.
override function paidExactlyItsAsk(uint256 callsA, uint256 callsB) returns bool {
    require(_AycVenueA.withdrawCalls() != callsA && to_mathint(_AycVenueA.lastAsked()) == MV_VENUE_DRAW_ASK(),
        "SCOPE: the vault draws the whole claim, so the venue is asked for 198,726.25 USDC");
    return (_AycVenueA.withdrawCalls() == callsA || _AycVenueA.lastDelivered() == _AycVenueA.lastAsked())
        && (_AycVenueB.withdrawCalls() == callsB || _AycVenueB.lastDelivered() == _AycVenueB.lastAsked());
}

// NOTE: The rule as written, over the setup above, at drawFloat; the rule's own run files take any start.
use rule hlMvAnExactlyPaidPayerDoorWithNoWriteOffKeepsTheCustodySlack;
