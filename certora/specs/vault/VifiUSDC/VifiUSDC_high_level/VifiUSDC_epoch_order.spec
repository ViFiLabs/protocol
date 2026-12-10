// After a request opens an epoch, a retiming can leave it eligible past the next cutoff. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-RC-27: after a request opens an epoch, a retiming can leave it eligible past the next cutoff.
rule rcVuARetimingCanLeaveAnEpochEligibleAfterTheNextCutoff(env e1, env e2, env e3, uint256 shares,
    address controller, address owner, uint64 cooldown, uint64 length)
{
    setupVifiUSDCValidState(e1);
    setupVifiUSDCValidState(e2);
    setupVifiUSDCValidState(e3);
    require(e1.block.timestamp <= e2.block.timestamp && e2.block.timestamp <= e3.block.timestamp,
        "SCOPE: the request, the retiming and the roll, in time order");
    mathint openBefore = ghostVuEpochIndex64;

    uint256 requested = requestRedeem(e1, shares, controller, owner);
    uint64 epoch = require_uint64(requested);
    setEpochTiming(e2, cooldown, length);
    rollOpenEpoch(e3);

    bool opened = to_mathint(epoch) == openBefore + 1;
    bool nextOpened = ghostVuEpochIndex64 > epoch;
    satisfy(opened && nextOpened
        && ghostVuEpochEligibleTime64[epoch] > ghostVuEpochCutoffTime64[require_uint64(epoch + 1)],
        "a retiming leaves the epoch a request opened eligible after the next cutoff");
}
