// A redemption pays the exact price of the user's oldest unclaimed epoch, whose totals stay unchanged. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_high_level_definitions.spec";

// The scene's neighbour models, bound at every setup (as the runner).
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws (as the runner).
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-HL-01: a redemption pays the exact price of the user's oldest unclaimed epoch, whose totals stay unchanged.
// NOTE: A split redemption never pricing more than the whole follows by the mulDiv floors, not checked as one rule.
rule hlVuOneRedemptionPricesAtTheHead(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    uint256 priced = settlementAssetsExt(e, head, shares);
    mathint obligationBefore = ghostVuEpochObligation256[head];
    mathint batchBefore = ghostVuEpochSharesRequested256[head];

    uint256 assets = redeem(e, shares, receiver, controller);

    assert(assets == priced, "a redemption pays the head epoch's price for its shares");
    assert(ghostVuEpochObligation256[head] == obligationBefore && ghostVuEpochSharesRequested256[head] == batchBefore,
        "a redemption leaves the head epoch's obligation and batch as they were");
}
