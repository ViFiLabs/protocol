// In a funded vault, dust clearing moves no other claim; a claim under an unmarked loss starts no one's wait. Own file: by topic only.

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

// VU-HL-05: a claim under an unmarked loss never starts the wait for every other claimant.
rule hlVuAClaimUnderAnUnmarkedLossNeverShutsOtherClaimantsOut(env e, uint256 shares, address receiver,
    address controller, address other, uint64 ep)
{
    setupVifiUSDCValidState(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    require(other != controller, "SCOPE: the claim is about a controller other than the one redeeming");
    require(ghostMvCvlResidual256 != 0,
        "SCOPE: a loss awaits its mark; with none, a claim cannot break the cover and VU-HL-02 carries the claim");

    bool coversBefore = VU_FLOAT_COVERS_THE_RESERVATION();
    uint256 otherBefore = claimableExt(e, ep, other);

    redeem(e, shares, receiver, controller);

    assert(coversBefore && otherBefore > 0 => claimableExt(e, ep, other) > 0,
        "one claimant's redemption never leaves another claimant with nothing to claim");
}
