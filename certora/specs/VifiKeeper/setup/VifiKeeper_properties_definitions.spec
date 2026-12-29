// The contract alias, definitions and helper functions of the VifiKeeper properties spec, which imports this file.

using VifiKeeperPayloadEncoder as _VifiKeeperPayloadEncoder;

// No rule of this scene enters createCurrency: properties.conf leaves it out, so the Issuer's stake pull, the factory
// call and the genesis seed it runs are unchecked. The ten parametric rules check every other keeper entry.

// Whether the governance lets caller run the keeper's entry selector now: the one question _onlyGovernance asks.
function vkGovernanceAllows(address caller, uint32 selector) returns bool {
    return VIFI_GOVERNANCE_ALLOWS(caller, _VifiKeeper, to_bytes4(selector));
}

// The permission each depth door of the core needs: the keeper's own entry selector, which its gate asks about.
definition VK_ADD_DEPTH_PERMISSION() returns uint32 = sig:addDepth(bytes32, uint256, uint160, uint160).selector;

definition VK_REMOVE_DEPTH_PERMISSION() returns uint32 = sig:removeDepth(bytes32, uint256).selector;

// The permission the core's write down needs, the same way.
definition VK_WRITE_DOWN_PERMISSION() returns uint32 = sig:writeDown(address, uint256, bytes32).selector;

// The door code of the core's writeDown, next after the core model's eleven (VifiKeeper_writedown_escrow.spec).
definition WRITE_DOWN_VK_CVL() returns mathint = 12;

// The Guarantor exits the core books for an owner: an exit request, a removal and a book claim.
definition VK_GUARANTOR_EXIT_DOOR(mathint door) returns bool =
    door == REQUEST_REMOVE_LIQUIDITY_MV_CVL() || door == REMOVE_LIQUIDITY_MV_CVL() || door == CLAIM_BOOK_MV_CVL();

// The calls the keeper has made into the core's keeper doors, all twelve together.
definition VK_CORE_DOOR_CALLS() returns mathint =
    ghostMvCvlDoorCalls[ADD_LIQUIDITY_MV_CVL()] + ghostMvCvlDoorCalls[REQUEST_REMOVE_LIQUIDITY_MV_CVL()]
    + ghostMvCvlDoorCalls[REMOVE_LIQUIDITY_MV_CVL()] + ghostMvCvlDoorCalls[CLAIM_BOOK_MV_CVL()]
    + ghostMvCvlDoorCalls[SWEEP_SSAMM_MV_CVL()] + ghostMvCvlDoorCalls[ADD_DEPTH_MV_CVL()]
    + ghostMvCvlDoorCalls[REMOVE_DEPTH_MV_CVL()] + ghostMvCvlDoorCalls[REALIZE_FOR_LOSS_MV_CVL()]
    + ghostMvCvlDoorCalls[MARK_YIELD_MV_CVL()] + ghostMvCvlDoorCalls[DECLARE_TERMINATION_MV_CVL()]
    + ghostMvCvlDoorCalls[ENFORCE_TERMINATION_MV_CVL()] + ghostMvCvlDoorCalls[WRITE_DOWN_VK_CVL()];

// The keeper entry that runs each core door: the entry of the same name, and the genesis for the deposit door, which
// seeds the Issuer's book through it (VifiKeeper._createCurrency).
definition VK_ENTRY_OF_DOOR(mathint door, method f) returns bool =
    (door == ADD_DEPTH_MV_CVL() && f.selector == sig:addDepth(bytes32, uint256, uint160, uint160).selector)
    || (door == REMOVE_DEPTH_MV_CVL() && f.selector == sig:removeDepth(bytes32, uint256).selector)
    || (door == REALIZE_FOR_LOSS_MV_CVL() && f.selector == sig:realizeForLoss().selector)
    || (door == MARK_YIELD_MV_CVL() && f.selector == sig:markYield().selector)
    || (door == DECLARE_TERMINATION_MV_CVL() && f.selector == sig:declareTermination(bytes32).selector)
    || (door == ENFORCE_TERMINATION_MV_CVL() && f.selector == sig:enforceTermination(bytes32).selector)
    || (door == ADD_LIQUIDITY_MV_CVL()
        && (f.selector == sig:addLiquidity(bytes32, uint256, uint256, uint256).selector
            || f.selector == sig:createCurrency(ViFiFactory.CurrencyParams, VifiKeeper.IssuerPermit).selector))
    || (door == REQUEST_REMOVE_LIQUIDITY_MV_CVL()
        && f.selector == sig:requestRemoveLiquidity(bytes32, uint256).selector)
    || (door == REMOVE_LIQUIDITY_MV_CVL() && f.selector == sig:removeLiquidity(bytes32, uint256, uint256).selector)
    || (door == CLAIM_BOOK_MV_CVL() && f.selector == sig:claimBook(bytes32).selector)
    || (door == SWEEP_SSAMM_MV_CVL() && f.selector == sig:sweepssAMM(bytes32).selector)
    || (door == WRITE_DOWN_VK_CVL() && f.selector == sig:writeDown(address, uint256, bytes32).selector);

// The questions the keeper has put to the governance: its canCall and isCurator calls together.
definition VK_GOVERNANCE_QUESTIONS() returns mathint =
    ghostVifiGovernanceCanCallCalls[_VifiKeeper] + ghostVifiGovernanceIsCuratorCalls[_VifiKeeper];

// A Guarantor deposit whose caller is not the core, so its legs reach the core from outside it.
function vkRequireCoreIsNotTheCaller(env e) {
    require(e.msg.sender != _VifiKeeper.metaVifi(), "SAFE: the core calls no keeper entry (MetaVifi.onlyKeeper)");
}

// A caller the governance admits to no keeper entry and does not count as a Curator.
function vkRequireCallerWithNoKeeperRole(env e) {
    require(forall bytes4 selector. !ghostVifiGovernanceImmediate[e.msg.sender][_VifiKeeper][selector],
        "SCOPE: the witnessed caller holds no keeper role");
    require(!ghostVifiGovernanceIsCurator[e.msg.sender], "SCOPE: the witnessed caller is no Curator");
}
