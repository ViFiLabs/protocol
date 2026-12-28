// A pause stops the keeper's six user calls into a stable pool, and its end opens them. Own file: its own definitions.

import "setup/VifiKeeper_base.spec";
import "setup/VifiKeeper_solo.spec";
import "setup/VifiKeeper_properties_definitions.spec";
import "setup/VifiKeeper_writedown_escrow.spec";
import "setup/VifiKeeper_reverts_paused_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// --- reverts ---

// VK-RV-08: in a protocol or currency pause, the keeper refuses all six stable pool calls.
// NOTE: A deposit, an exit request, a payout, a book claim, a held leg's claim and a sweep, whoever calls them.
rule rvVkEveryStablePoolEntryRefusesWhilePaused(env e, method f, bytes32 id)
filtered { f -> VK_STABLE_POOL_ENTRY(f) } {
    setupVifiKeeper(e);

    bool paused = vkPausedAt(e, id);

    bool reverted = vkStablePoolEntryRefused(e, f, id);

    assert(paused => reverted, "nobody enters, leaves or sweeps a stable pool through the keeper before the deadline");
}

// --- reachability ---

// VK-RC-18: each of the keeper's six stable pool calls can run the second a pause ends.
rule rcVkEveryStablePoolEntryOpensAsThePauseEnds(env e, method f, bytes32 id)
filtered { f -> VK_STABLE_POOL_ENTRY(f) } {
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);
    vkRequireCallerWithNoKeeperRole(e);
    require(to_mathint(e.block.timestamp) == ghostMvCvlPausedUntil256
        || to_mathint(e.block.timestamp) == to_mathint(mvPausedUntilOfCVL(id)),
        "SCOPE: the call lands on the deadline itself, the first second the pause no longer covers");

    bool reverted = vkStablePoolEntryRefused(e, f, id);

    satisfy(!reverted, "a caller with no keeper role gets through once the deadline is reached");
}
