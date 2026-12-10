// Entry file for the deposit limit rule, its gate answering; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "VifiUSDC_erc4626_max_deposit_answers.spec";
import "../setup/core/VifiUSDC_termination_gate_answers_definitions.spec";

// Runs the deposit limit's answer rule on the fixed code with the fix's termination gate bound to an answer that never
// reverts. It states its rule as written.

// The scene's neighbour models, bound at every setup (the rule's spec's, restated here).
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// TRUSTED: the fix's gate never reverts, as v4 holds each position's FT; it drops the gas of a long currency list
override function vuCoreTerminationPendingCVL() returns bool {
    return ghostVuTgTerminationPending;
}

// The keeper's mark moves the core's marks, which the core model redraws (the rule's spec's, restated here).
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The core model's venue status answer, its unreadable venues capped, each an address (the rule's spec's, restated).
override function mvAycStatusCVL() returns (uint256, address[], uint256) {
    address[] unreadable;
    require(unreadable.length <= MAX_AYC_UNREADABLE_VU_CVL(),
        "UNSAFE: at most two unreadable venues, the core scenes' two-venue cap; a longer list is cut");
    require(unreadable.length > 0 => to_mathint(unreadable[0]) < 2^160,
        "SAFE: the core lists venues by address, each fits 160 bits");
    require(unreadable.length > 1 => to_mathint(unreadable[1]) < 2^160,
        "SAFE: the core lists venues by address, each fits 160 bits");
    return (require_uint256(ghostMvCvlAycTotal256), unreadable, require_uint256(ghostMvCvlAycFrozenHeld256));
}

// NOTE: The rule as written, the termination gate bound.
use rule maxDepositNeverReverts;
