// What a redemption and dust clearing pay, and leave to every other claim. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_high_level_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-HL-04: while the vault is funded, clearing one user's dust never changes another user's claim.
rule hlVuDustClearingLeavesAnotherControllersClaimUnchanged(env e, address controller, address other, uint64 ep) {
    setupVifiUSDCValidState(e);
    require(other != controller, "SCOPE: the claim is about a controller other than the one cleared");

    bool coversBefore = VU_FLOAT_COVERS_THE_RESERVATION();
    uint256 otherBefore = claimableExt(e, ep, other);

    clearDust(e, controller);

    assert(coversBefore => claimableExt(e, ep, other) == otherBefore,
        "clearing one claimant's dust never moves another claimant's share");
}

// VU-HL-37: dust clearing closes only priced requests worth less than one smallest USDC unit.
// NOTE: The clearing loop is checked over lists of at most two entries.
rule hlVuDustClearingDischargesOnlyWhatCannotPay(env e, address controller, uint64 ep) {
    setupVifiUSDCValidState(e);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint claimedBefore = ghostVuClaimed256[ep][controller];
    uint256 remaining = require_uint256(ghostVuRequested256[ep][controller] - claimedBefore);
    mathint payable = settlementAssetsExt(e, ep, remaining);

    clearDust(e, controller);

    assert(ghostVuClaimed256[ep][controller] > claimedBefore => pricedBefore && payable == 0,
        "only a request worth less than one raw unit is cleared as dust");
}

// VU-HL-01: a redemption reports exactly its shares' price in the user's oldest unclaimed epoch.
// NOTE: A split redemption never pricing more than the whole follows by the mulDiv floors, not checked as one rule.
rule hlVuOneRedemptionPricesAtTheHead(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    uint256 priced = settlementAssetsExt(e, head, shares);

    uint256 assets = redeem(e, shares, receiver, controller);

    assert(assets == priced, "a redemption pays the head epoch's price for its shares");
}

// VU-HL-01c: a redemption leaves the obligation and batch of the user's oldest unclaimed epoch unchanged.
rule hlVuOneRedemptionLeavesTheHeadEpochsTotals(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    mathint obligationBefore = ghostVuEpochObligation256[head];
    mathint batchBefore = ghostVuEpochSharesRequested256[head];

    redeem(e, shares, receiver, controller);

    assert(ghostVuEpochObligation256[head] == obligationBefore && ghostVuEpochSharesRequested256[head] == batchBefore,
        "a redemption leaves the head epoch's obligation and batch as they were");
}

// --- reachability ---

// VU-RC-43: while the vault stays funded, a redemption can lower its own user's claim.
rule rcVuWhileFundedARedemptionCanLowerItsOwnUsersClaim(env e, uint256 shares, address receiver, address controller,
    uint64 ep)
{
    setupVifiUSDCValidState(e);
    requireInvariant controllerRequestAtMostTheBatch(e);

    bool coversBefore = VU_FLOAT_COVERS_THE_RESERVATION();
    uint256 claimBefore = claimableExt(e, ep, controller);

    redeem(e, shares, receiver, controller);

    satisfy(coversBefore && VU_FLOAT_COVERS_THE_RESERVATION() && claimableExt(e, ep, controller) < claimBefore,
        "a redemption lowers its own user's claim while the vault stays funded");
}
