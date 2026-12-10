// A redemption moves no other claim while no loss awaits its mark. Own file: a restated twin, on its own conf.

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

// VU-HL-02b: funded, with no loss awaiting its mark, a redemption never moves another user's claim.
// NOTE: The cover premise stands before the call; a residual awaiting its mark is the fixed-view rule's.
rule hlVuRedeemWithNoUnmarkedLossLeavesAnotherControllersClaimUnchanged(env e, uint256 shares, address receiver,
    address controller, address other, uint64 ep)
{
    setupVifiUSDCValidState(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    require(other != controller, "SCOPE: another controller than the one redeeming");
    require(ghostMvCvlResidual256 == 0, "SCOPE: no loss awaits its mark");

    bool coversBefore = VU_FLOAT_COVERS_THE_RESERVATION();
    uint256 otherBefore = claimableExt(e, ep, other);

    redeem(e, shares, receiver, controller);

    assert(coversBefore => claimableExt(e, ep, other) == otherBefore,
        "a redemption never moves another claimant's share");
}
