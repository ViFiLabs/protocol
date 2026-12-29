// Entry file for the deposit refused by the adapter's floor, with the core its caller. Own file: that start.

import "SusdsAdapter_properties_rate_reverts.spec";
import "setup/SusdsAdapter_properties_rate_reverts_floor_definitions.spec";

// The rule's own file, word for word: the pins on this conf's models.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The scene's valid-state setup word for word, then the start.
override function setupBaseAYCAdapterValidState(env e) {
    setupBaseAYCAdapterInstance(e);
    requireInvariant premiumBoundIsAtMostTheMaximum();
    requireInvariant adapterCoreIsNonzero();
    setupSusdsQuoteUnderTheFloorPoint(e);
}

// NOTE: The rule as written, over the setup above; properties_rate_reverts.conf takes it from any start.
// NOTE: The amount stays the rule's free input, up to the core's idle USDC; the rule's own premise leaves out zero.
use rule rvAyDepositThroughPsm3AtOneRateRefusesAQuoteUnderTheFloor;
