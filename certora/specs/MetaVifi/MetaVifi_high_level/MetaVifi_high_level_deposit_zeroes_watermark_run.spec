// Entry file for a deposit that takes its venue's watermark to zero, from one start. Own file: that start.

import "MetaVifi_high_level.spec";
import "../setup/venues/MetaVifi_one_venue_point_definitions.spec";

// The scene's setup word for word and its proved valid state, then one venue marked at one raw unit.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiInvariants(e);
    mvOneVenueCurrency(e);
    mvOneVenueAsListed(e);
    mvOneUnitWatermarkBooks();
    mvOneUnitWatermarkVenue(e);
    mvRealHolder(e.msg.sender);
    require(e.msg.value == 0, "SAFE: the call takes no ether");
}

// NOTE: The rule as written, over the setup above; the rule's own run file takes any start.
// NOTE: It speaks of watermarks of a raw unit or two: the adapter refuses a deposit that costs over 2 raw units.
use rule hlMvADepositThatZeroesAWatermarkCostsTheFloatTheDepositAndTheWatermark;
