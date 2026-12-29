// An exit-fee change never changes the rounded-up fee charged on shares already queued. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/pricing/VifiUSDC_depth_fee_floor_answers_definitions.spec";
import "../setup/high_level/VifiUSDC_high_level_exit_fee_queued_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- high_level ---

// VU-HL-86a: an exit-fee change never moves the rounded-up fee of a request alone in its epoch.
// NOTE: The expected fee is rounded up, as the vault bills it.
rule hlVuAnExitFeeChangeLeavesQueuedSharesAtTheirRequestFeeRoundedUp(env e1, env e2, env e3, uint256 shares,
    address controller, address owner, uint16 entryBps, uint16 exitBps, uint16 mgmtBps, uint16 perfBps)
{
    setupVifiUSDCValidState(e1);
    setupVifiUSDCLaterCallEnv(e2);
    setupVifiUSDCLaterCallEnv(e3);
    require(e1.block.timestamp <= e2.block.timestamp && e2.block.timestamp <= e3.block.timestamp,
        "SCOPE: the request, the fee change and the fulfilment, in time order");

    // The getter's load binds the fee mirror to storage before it is read.
    uint16 entryNow; uint16 exitNow; uint16 mgmtNow; uint16 perfNow;
    entryNow, exitNow, mgmtNow, perfNow = fees(e1);

    uint256 requested = requestRedeem(e1, shares, controller, owner);
    uint64 epoch = require_uint64(requested);
    // The rate the request's epoch holds once the request joins it, the one the vault charges at fulfilment.
    mathint feeAtRequest = ghostVuEpochExitFeeBps16[epoch];
    bool onlyThisRequest = ghostVuEpochSharesRequested256[epoch] == to_mathint(shares);
    setFees(e2, entryBps, exitBps, mgmtBps, perfBps);
    bool settlesTheRequest = ghostVuSettlementEpoch64 == to_mathint(epoch);

    fulfillEpoch(e3);

    mathint gross = ghostVuEpochSharesRequested256[epoch] * ghostVuEpochPE256[epoch] / SHARE_PRICE_TO_USDC_VU_CVL();
    assert(onlyThisRequest && settlesTheRequest
        => ghostVuEpochObligation256[epoch] == gross - (gross * feeAtRequest + BPS_VU_CVL() - 1) / BPS_VU_CVL(),
        "a queued request is paid at its request's exit fee, rounded up");
}
