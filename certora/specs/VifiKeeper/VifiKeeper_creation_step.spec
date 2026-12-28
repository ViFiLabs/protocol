// What the keeper's creation step does to tokens and the protocol, at every name and signature. Own file: own harness.

import "setup/VifiKeeper_creation_step_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// --- variable_transitions ---

// VK-VT-01b: a creation step moves the keeper's own balance of no token.
// NOTE: The handover spec checks that a creation runs this step once and moves nothing outside it.
rule vtVkACreationStepMovesNoKeeperTokens(env e, ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit,
    address token)
{
    setupVifiKeeper(e);
    require(forall bytes32 witness. !ghostPermit2SignatureValid[_VifiKeeper][witness],
        "TRUSTED: Permit2 takes no permit the keeper cannot sign");

    mathint keeperBefore = ghostERC20Balances128[token][_VifiKeeper];

    _VifiKeeper.createCurrencyStep(e, p, permit);

    mathint keeperAfter = ghostERC20Balances128[token][_VifiKeeper];

    assert(keeperAfter == keeperBefore, "a creation leaves no token in the keeper and takes none out");
}

// VK-VT-02b: a creation step calls no protocol function but the liquidity deposit.
// NOTE: The handover spec checks that a creation runs this step once and moves nothing outside it.
rule vtVkACreationStepCallsOnlyTheDeposit(env e, ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit,
    mathint door)
{
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[door];

    _VifiKeeper.createCurrencyStep(e, p, permit);

    mathint callsAfter = ghostMvCvlDoorCalls[door];

    assert(callsAfter != callsBefore => door == ADD_LIQUIDITY_MV_CVL(), "a creation runs no core call but the deposit");
}

// VK-VT-03b: a creation step asks the protocol for at most one call.
// NOTE: The handover spec checks that a creation runs this step once and moves nothing outside it.
rule vtVkACreationStepAsksTheCoreAtMostOnce(env e, ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit) {
    setupVifiKeeper(e);

    mathint callsBefore = VK_CORE_DOOR_CALLS();

    _VifiKeeper.createCurrencyStep(e, p, permit);

    mathint callsAfter = VK_CORE_DOOR_CALLS();

    assert(callsAfter - callsBefore <= 1, "a creation makes at most one core call");
}

// --- access_control ---

// VK-AC-05b: a creation step spends no allowance granted to the keeper.
// NOTE: The handover spec checks that a creation runs this step once and moves nothing outside it.
rule acVkACreationStepSpendsNoKeeperAllowance(env e, ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit,
    address token, address owner)
{
    setupVifiKeeper(e);

    mathint allowanceBefore = ghostERC20Allowances256[token][owner][_VifiKeeper];

    _VifiKeeper.createCurrencyStep(e, p, permit);

    mathint allowanceAfter = ghostERC20Allowances256[token][owner][_VifiKeeper];

    assert(allowanceAfter >= allowanceBefore, "a creation spends no allowance granted to the keeper");
}

// VK-AC-10b: a creation step claims no held exit leg.
// NOTE: The handover spec checks that a creation runs this step once and moves nothing outside it.
rule acVkACreationStepClaimsNoHeldLeg(env e, ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit) {
    setupVifiKeeper(e);

    mathint claimsBefore = ghostVkEscrowClaims;

    _VifiKeeper.createCurrencyStep(e, p, permit);

    mathint claimsAfter = ghostVkEscrowClaims;

    assert(claimsAfter == claimsBefore, "a creation claims no held leg");
}

// --- high_level ---

// VK-HL-37a: a creation step seeds its Issuer's book once, by a deposit of the factory's seed.
// NOTE: The handover spec checks that a creation runs this step once, on the inputs it was given.
rule hlVkACreationStepSeedsTheIssuerThroughTheDeposit(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);

    mathint depositsBefore = ghostMvCvlDoorCalls[ADD_LIQUIDITY_MV_CVL()];

    bytes32 id = _VifiKeeper.createCurrencyStep(e, p, permit);

    mathint depositsAfter = ghostMvCvlDoorCalls[ADD_LIQUIDITY_MV_CVL()];

    assert(depositsAfter == depositsBefore + 1, "a genesis asks the core for one deposit");
    assert(ghostMvCvlLastDoor == ADD_LIQUIDITY_MV_CVL() && ghostMvCvlLastId == id,
        "the last core function called is the deposit for the new currency");
    assert(ghostMvCvlLastOwner == p.issuer, "the genesis shares are booked for the Issuer");
    assert(ghostMvCvlLastAmountA == ghostViFiFactorySeedWF[id]
        && ghostMvCvlLastAmountB == ghostViFiFactorySeedRwaAmount[id] && ghostMvCvlLastAmountC == 1,
        "the deposit carries the factory's seed and a share floor of one");
}

// VK-HL-38a: a creation step takes exactly the USDC stake and the fiat seed from its Issuer.
// NOTE: The handover spec checks that a creation runs this step once, on its own inputs, and moves no other token.
rule hlVkACreationStepTakesExactlyTheStakeAndTheSeed(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit, address token)
{
    setupVifiKeeper(e);

    address core = _VifiKeeper.metaVifi();
    mathint stake = issuerUsdcGenesisCVL(p.provision);
    mathint issuerBefore = ghostERC20Balances128[token][p.issuer];

    bytes32 id = _VifiKeeper.createCurrencyStep(e, p, permit);

    mathint seed = ghostViFiFactorySeedRwaAmount[id];
    mathint owed = (token == _VifiKeeper.usdc() ? stake : 0) + (token == p.rwaFiat ? seed : 0);
    mathint issuerAfter = ghostERC20Balances128[token][p.issuer];

    // SCOPE: an Issuer apart from the core, which has no isValidSignature for Permit2 to take it as an owner
    assert(p.issuer != core => issuerBefore - issuerAfter == owed,
        "the Issuer pays exactly the stake and the seed, nothing more");
}

// VK-HL-39a: a creation step lowers the protocol's reported NAV by at most one raw USDC unit.
// NOTE: The handover spec checks that a creation runs this step once and leaves the NAV alone outside it.
rule hlVkACreationStepLowersTheNavByAtMostOneUnit(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);

    mathint navBefore = MV_CVL_NAV_WAD() / 1000000000000;

    _VifiKeeper.createCurrencyStep(e, p, permit);

    mathint navAfter = MV_CVL_NAV_WAD() / 1000000000000;

    assert(navAfter + GENESIS_NAV_TOLERANCE_VK_CVL() >= navBefore,
        "the NAV after a genesis is at most one unit below the NAV before");
}

// VK-HL-40a: a creation adds exactly the stake and seed to the protocol, nothing to the keeper.
// NOTE: The handover spec checks that a creation runs this step once, on its own inputs, and moves no other token.
rule hlVkACreationStepLandsTheStakeAndTheSeedInTheCore(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit, address token)
{
    setupVifiKeeper(e);

    address core = _VifiKeeper.metaVifi();
    mathint stake = issuerUsdcGenesisCVL(p.provision);
    mathint coreBefore = ghostERC20Balances128[token][core];
    mathint keeperBefore = ghostERC20Balances128[token][_VifiKeeper];

    bytes32 id = _VifiKeeper.createCurrencyStep(e, p, permit);

    mathint seed = ghostViFiFactorySeedRwaAmount[id];
    mathint owed = (token == _VifiKeeper.usdc() ? stake : 0) + (token == p.rwaFiat ? seed : 0);

    // SCOPE: an Issuer apart from the core and the keeper, the two balances the rule reads
    assert(p.issuer != core && p.issuer != _VifiKeeper
        => ghostERC20Balances128[token][core] - coreBefore == owed
            && ghostERC20Balances128[token][_VifiKeeper] == keeperBefore,
        "each token lands on the core as owed and never on the keeper");
}

// --- reachability ---

// VK-RC-19: a creation step can complete with a name and a signature past the short lengths.
rule rcVkACreationStepCanCompleteAtLongInputs(env e, ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit) {
    setupVifiKeeper(e);

    _VifiKeeper.createCurrencyStep(e, p, permit);

    satisfy(p.currencyName.length > 32 && permit.signature.length > 65 && issuerUsdcGenesisCVL(p.provision) > 0);
}
