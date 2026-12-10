// The deposit limit view always answers. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_senior_claims_width.spec";
import "../setup/core/VifiUSDC_ayc_unreadable_cap.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The core model's venue status answer, its list of unreadable venues capped, each entry an address.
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

// ERC4626-18: outside a call into the protocol, reading the deposit limit never fails.
// "MUST NOT revert."
// NOTE: Core views read as answering outside core calls and within model widths.
rule maxDepositNeverReverts(env e, address receiver) {
    setupVifiUSDCValidState(e);
    require(VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD(),
        "UNSAFE: the unpaid obligations plus pending fees, widened to WAD, fit 256 bits");

    maxDeposit@withrevert(e, receiver);

    assert(!lastReverted, "the deposit limit is always readable");
}
