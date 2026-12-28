// What a genesis takes from its Issuer, puts in the core, and does to the core's NAV. Own file: by topic only.

import "VifiKeeper_genesis_seed.spec";

// The scene's neighbour models, bound at every setup; an override binds only in the spec a conf verifies.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// --- high_level ---

// VK-HL-38: a genesis takes exactly the USDC stake and rwaFiat seed from its Issuer, nothing else.
// NOTE: Read at a 32 byte currency name and a 65 byte signature, which reach only the witness and Permit2.
rule hlVkCreateCurrencyTakesExactlyTheStakeAndTheSeed(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit, address token)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    address core = _VifiKeeper.metaVifi();
    mathint stake = issuerUsdcGenesisCVL(p.provision);
    mathint issuerBefore = ghostERC20Balances128[token][p.issuer];

    bytes32 id = createCurrency(e, p, permit);

    mathint seed = ghostViFiFactorySeedRwaAmount[id];
    mathint owed = (token == _VifiKeeper.usdc() ? stake : 0) + (token == p.rwaFiat ? seed : 0);
    mathint issuerAfter = ghostERC20Balances128[token][p.issuer];

    // SCOPE: an Issuer apart from the core, which has no isValidSignature for Permit2 to take it as an owner
    assert(p.issuer != core => issuerBefore - issuerAfter == owed,
        "the Issuer pays exactly the stake and the seed, nothing more");
}

// VK-HL-39: a genesis lowers the protocol's reported NAV by at most one raw USDC unit.
// NOTE: Read at a 32 byte currency name and a 65 byte signature, which reach only the witness and Permit2.
rule hlVkCreateCurrencyLowersTheNavByAtMostOneUnit(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    mathint navBefore = MV_CVL_NAV_WAD() / 1000000000000;

    createCurrency(e, p, permit);

    mathint navAfter = MV_CVL_NAV_WAD() / 1000000000000;

    assert(navAfter + GENESIS_NAV_TOLERANCE_VK_CVL() >= navBefore,
        "the NAV after a genesis is at most one unit below the NAV before");
}

// VK-HL-40: a genesis adds exactly the stake and seed to the protocol, nothing to the keeper.
// NOTE: Read at a 32 byte currency name and a 65 byte signature only.
rule hlVkCreateCurrencyLandsTheStakeAndTheSeedInTheCore(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit, address token)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    address core = _VifiKeeper.metaVifi();
    mathint stake = issuerUsdcGenesisCVL(p.provision);
    mathint coreBefore = ghostERC20Balances128[token][core];
    mathint keeperBefore = ghostERC20Balances128[token][_VifiKeeper];

    bytes32 id = createCurrency(e, p, permit);

    mathint seed = ghostViFiFactorySeedRwaAmount[id];
    mathint owed = (token == _VifiKeeper.usdc() ? stake : 0) + (token == p.rwaFiat ? seed : 0);

    // SCOPE: an Issuer apart from the core and the keeper, the two balances the rule reads
    assert(p.issuer != core && p.issuer != _VifiKeeper
        => ghostERC20Balances128[token][core] - coreBefore == owed
            && ghostERC20Balances128[token][_VifiKeeper] == keeperBefore,
        "each token lands on the core as owed and never on the keeper");
}
