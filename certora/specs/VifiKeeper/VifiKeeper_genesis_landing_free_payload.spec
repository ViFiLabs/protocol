// Entry file for the landing rule at every payload length; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "VifiKeeper_genesis_pull.spec";

// The scene's neighbour models, bound at every setup; an override binds only in the spec a conf verifies.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// Every payload length: the pins of the genesis seed's helper lifted, so the landing's rule runs on a free name and
// signature.
override function vkRequireShortPayload(ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit) {
}

use rule hlVkCreateCurrencyLandsTheStakeAndTheSeedInTheCore;
