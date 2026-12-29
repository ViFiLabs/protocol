// A genesis seeds its Issuer's book once through the core's deposit, with the factory's seed. Own file: by topic only.

import "setup/VifiKeeper_base.spec";
import "setup/VifiKeeper_solo.spec";
import "setup/VifiKeeper_genesis_seed_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// --- high_level ---

// VK-HL-37: a genesis seeds its Issuer's book once, by a core deposit of the factory's seed.
// NOTE: Read at a 32 byte currency name and a 65 byte signature, which reach only the witness and Permit2.
rule hlVkCreateCurrencySeedsTheIssuerThroughTheDepositDoor(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    mathint depositsBefore = ghostMvCvlDoorCalls[ADD_LIQUIDITY_MV_CVL()];

    bytes32 id = createCurrency(e, p, permit);

    mathint depositsAfter = ghostMvCvlDoorCalls[ADD_LIQUIDITY_MV_CVL()];

    assert(depositsAfter == depositsBefore + 1, "a genesis asks the core for one deposit");
    assert(ghostMvCvlLastDoor == ADD_LIQUIDITY_MV_CVL() && ghostMvCvlLastId == id,
        "the last core function called is the deposit for the new currency");
    assert(ghostMvCvlLastOwner == p.issuer, "the genesis shares are booked for the Issuer");
    assert(ghostMvCvlLastAmountA == ghostViFiFactorySeedWF[id]
        && ghostMvCvlLastAmountB == ghostViFiFactorySeedRwaAmount[id] && ghostMvCvlLastAmountC == 1,
        "the deposit carries the factory's seed and a share floor of one");
}
