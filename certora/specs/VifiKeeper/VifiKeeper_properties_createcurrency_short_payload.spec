// createCurrency keeps no tokens, makes at most one deposit call, and acts only for allowed callers. Own file: its short payload pins.

import "VifiKeeper_properties.spec";
import "setup/VifiKeeper_genesis_seed_definitions.spec";

// The scene's neighbour models, bound at every setup; an override binds only in the spec a conf verifies.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// The createCurrency instance of the properties spec's ten parametric rules, each body as its rule writes it with
// the call fixed to createCurrency, at the 32 byte name and 65 byte signature the genesis rules are read at.

// VK-VT-01a: createCurrency moves the keeper's own balance of no token.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
rule vtVkNoKeeperEntryMovesTheKeepersTokensOnAShortCreateCurrency(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit, address token)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);
    require(forall bytes32 witness. !ghostPermit2SignatureValid[_VifiKeeper][witness],
        "TRUSTED: Permit2 takes no permit the keeper cannot sign");

    mathint keeperBefore = ghostERC20Balances128[token][_VifiKeeper];

    createCurrency(e, p, permit);

    mathint keeperAfter = ghostERC20Balances128[token][_VifiKeeper];

    assert(keeperAfter == keeperBefore, "no keeper entry leaves a token in the keeper or takes one out");
}

// VK-VT-02a: createCurrency calls no protocol function but the liquidity deposit.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
rule vtVkACoreDoorMovesOnlyThroughItsOwnEntryOnAShortCreateCurrency(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit, mathint door)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    mathint callsBefore = ghostMvCvlDoorCalls[door];

    createCurrency(e, p, permit);

    mathint callsAfter = ghostMvCvlDoorCalls[door];

    assert(callsAfter != callsBefore => door == ADD_LIQUIDITY_MV_CVL(),
        "each core door runs only from its own keeper entry");
}

// VK-VT-03a: createCurrency asks the protocol for at most one call.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
rule vtVkAKeeperEntryAsksTheCoreAtMostOnceOnAShortCreateCurrency(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    mathint callsBefore = VK_CORE_DOOR_CALLS();

    createCurrency(e, p, permit);

    mathint callsAfter = VK_CORE_DOOR_CALLS();

    assert(callsAfter - callsBefore <= 1, "a keeper entry makes at most one core door call");
}

// VK-AC-01a: createCurrency adds no protocol depth for a caller without the addDepth permission.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
rule acVkOnlyAnAdmittedCallerReachesTheCoresAddDepthOnAShortCreateCurrency(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    bool admitted = vkGovernanceAllows(e.msg.sender, VK_ADD_DEPTH_PERMISSION());
    mathint callsBefore = ghostMvCvlDoorCalls[ADD_DEPTH_MV_CVL()];

    createCurrency(e, p, permit);

    mathint callsAfter = ghostMvCvlDoorCalls[ADD_DEPTH_MV_CVL()];

    assert(callsAfter != callsBefore => admitted, "only a caller admitted to addDepth adds depth at the core");
}

// VK-AC-02a: createCurrency removes no protocol depth for a caller without the removeDepth permission.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
rule acVkOnlyAnAdmittedCallerReachesTheCoresRemoveDepthOnAShortCreateCurrency(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    bool admitted = vkGovernanceAllows(e.msg.sender, VK_REMOVE_DEPTH_PERMISSION());
    mathint callsBefore = ghostMvCvlDoorCalls[REMOVE_DEPTH_MV_CVL()];

    createCurrency(e, p, permit);

    mathint callsAfter = ghostMvCvlDoorCalls[REMOVE_DEPTH_MV_CVL()];

    assert(callsAfter != callsBefore => admitted, "only a caller admitted to removeDepth removes depth at the core");
}

// VK-AC-03a: createCurrency declares no protocol termination for a caller who is not a Curator.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
rule acVkOnlyACuratorReachesTheCoresTerminationDeclarationOnAShortCreateCurrency(env e,
    ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    bool curator = ghostVifiGovernanceIsCurator[e.msg.sender];
    mathint callsBefore = ghostMvCvlDoorCalls[DECLARE_TERMINATION_MV_CVL()];

    createCurrency(e, p, permit);

    mathint callsAfter = ghostMvCvlDoorCalls[DECLARE_TERMINATION_MV_CVL()];

    assert(callsAfter != callsBefore => curator, "only a Curator declares a termination at the core");
}

// VK-AC-04a: createCurrency neither starts nor pays an exit of any Guarantor but its caller.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
// NOTE: Only the last owner the core was given is compared; a rule above shows that no exit call runs at all.
rule acVkAGuarantorExitReachesTheCoreOnlyForItsCallerOnAShortCreateCurrency(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit, mathint door)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    mathint callsBefore = ghostMvCvlDoorCalls[door];

    createCurrency(e, p, permit);

    mathint callsAfter = ghostMvCvlDoorCalls[door];
    address owner = ghostMvCvlLastOwner;

    assert(VK_GUARANTOR_EXIT_DOOR(door) && callsAfter != callsBefore => owner == e.msg.sender,
        "a Guarantor's exit is started or paid only by that Guarantor");
}

// VK-AC-05a: createCurrency spends no allowance the keeper holds from anyone but its caller.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
rule acVkOnlyTheOwnerSpendsItsAllowanceToTheKeeperOnAShortCreateCurrency(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit, address token, address owner)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    mathint allowanceBefore = ghostERC20Allowances256[token][owner][_VifiKeeper];

    createCurrency(e, p, permit);

    mathint allowanceAfter = ghostERC20Allowances256[token][owner][_VifiKeeper];

    assert(allowanceAfter < allowanceBefore => e.msg.sender == owner,
        "the keeper spends an allowance only on its owner's own call");
}

// VK-AC-09a: createCurrency writes down no venue for a caller without the writeDown permission.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
rule acVkOnlyAnAdmittedCallerReachesTheCoresWriteDownOnAShortCreateCurrency(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    bool admitted = vkGovernanceAllows(e.msg.sender, VK_WRITE_DOWN_PERMISSION());
    mathint callsBefore = ghostMvCvlDoorCalls[WRITE_DOWN_VK_CVL()];

    createCurrency(e, p, permit);

    mathint callsAfter = ghostMvCvlDoorCalls[WRITE_DOWN_VK_CVL()];

    assert(callsAfter != callsBefore => admitted, "only an admitted caller writes a venue down at the core");
}

// VK-AC-10a: createCurrency claims no held exit leg of any Guarantor but its caller.
// NOTE: Read at a 32 byte currency name and a 65 byte signature.
rule acVkAHeldLegIsClaimedOnlyForItsCallerOnAShortCreateCurrency(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    mathint claimsBefore = ghostVkEscrowClaims;

    createCurrency(e, p, permit);

    mathint claimsAfter = ghostVkEscrowClaims;
    address owner = ghostVkEscrowClaimOwner;

    assert(claimsAfter != claimsBefore => owner == e.msg.sender, "a held leg is claimed only by its own Guarantor");
}
