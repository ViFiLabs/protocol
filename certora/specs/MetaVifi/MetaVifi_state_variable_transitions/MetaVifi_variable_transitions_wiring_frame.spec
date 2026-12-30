// The swaps' frame for the core's wiring, and its governance address. Own file: no setup, one swap per conf.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

methods {
    function governance() external returns (address) envfree;
}

// MV-VT-53: no swap moves the vault, factory or keeper address.
// NOTE: No setup and no premise: from any state, the three addresses after the swap are the ones before it.
rule vtMvASwapNeverMovesTheWiring(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector
        || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
} {
    address vaultBefore = ghostMvVault;
    address factoryBefore = ghostMvFactory;
    address keeperBefore = ghostMvKeeper;

    f(e, args);

    assert(ghostMvVault == vaultBefore && ghostMvFactory == factoryBefore && ghostMvKeeper == keeperBefore,
        "no swap moves the vault, factory or keeper");
}

// MV-VT-54: no external function changes the governance address the core was built with.
// NOTE: No setup: from any state; the swaps run in their own confs, every other function in one. It cannot fail in this scene: governance() returns an immutable.
// UNSAFE: the mark, write-down, raise, termination and upgrade are not checked; an upgrade can change the address
rule vtMvNoCallMovesTheGovernance(env e, method f, calldataarg args) {
    address governanceBefore = governance();

    f(e, args);

    assert(governance() == governanceBefore, "the governance address never changes");
}
