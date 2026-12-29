// A keeper entry asks its own core call exactly once, and only gated entries ask the governance. Own file: by topic only.

import "setup/VifiKeeper_base.spec";
import "setup/VifiKeeper_solo.spec";
import "setup/VifiKeeper_properties_definitions.spec";
import "setup/VifiKeeper_writedown_escrow.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// Two door families of the keeper, each in one rule over every entry: an entry asks its own core door once, and
// only a gated entry asks the governance anything.

// The PoolManager calls back only the keeper that unlocked it, and the callback refuses every other caller.
// createCurrency is gated, so it asks the governance; the genesis seed spec shows its one deposit at short payloads.
// TRUSTED: conf cuts unlockCallback from every rule over all functions
// UNSAFE: conf cuts createCurrency from every rule over all functions

// --- variable_transitions ---

// VK-VT-04: a keeper entry asks its own core function exactly once.
// NOTE: Witnessed function by function by the properties spec's twelve reaches.
rule vtVkAKeeperEntryAsksItsOwnCoreDoorExactlyOnce(env e, method f, calldataarg args, mathint door)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[door];

    f(e, args);

    mathint callsAfter = ghostMvCvlDoorCalls[door];

    assert(VK_ENTRY_OF_DOOR(door, f) => callsAfter == callsBefore + 1,
        "its own core function's count moves by one at the call");
}

// VK-VT-05: only a gated keeper entry asks the governance anything.
// NOTE: Exempt: addDepth, removeDepth, writeDown, declareTermination. Each other has a reach.
rule vtVkOnlyAGatedKeeperEntryAsksTheGovernance(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    mathint questionsBefore = VK_GOVERNANCE_QUESTIONS();

    f(e, args);

    mathint questionsAfter = VK_GOVERNANCE_QUESTIONS();

    assert(questionsAfter != questionsBefore => f.selector == sig:addDepth(bytes32, uint256, uint160, uint160).selector
        || f.selector == sig:removeDepth(bytes32, uint256).selector
        || f.selector == sig:writeDown(address, uint256, bytes32).selector
        || f.selector == sig:declareTermination(bytes32).selector,
        "an open entry leaves the governance's question count unchanged");
}
