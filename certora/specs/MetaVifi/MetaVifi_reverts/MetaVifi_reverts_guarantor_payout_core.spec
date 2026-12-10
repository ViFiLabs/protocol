// No core refusal of a Guarantor payout the hook makes, terminated or theta readable. Own file: it omits its siblings' high level import.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reverts ---

// MV-RV-163: the core adds no refusal to a Guarantor payout the hook makes, terminated or with theta readable.
// NOTE: The hook is its model here, which pays and drops its own refusals; a ripe owner's side is the hook's rule.
rule rvMvTheCoreAddsNoRefusalToAGuarantorPayout(env e, bytes32 id, address owner) {
    SETUP_MV(e, e);
    requireInvariant stretchStartNotAfterNow(e);
    requireInvariant heldStartNotAfterStretchStart(e);
    requireInvariant breachTimeWithinTheRecordsAge(e);
    requireInvariant pauseStartNotAfterNow(e);
    requireInvariant pauseStartNotBeforeStretchStart(e);
    requireInvariant pausedTimeWithinTimeBelow(e);
    // While below, the final clock keeps the paused time inside the open stretch (step, _startBelow, repause)
    require(ghostMvOneThetaClockBelow
        => ghostMvOneThetaClockPausedFor40 <= ghostMvOneThetaClockPauseStartedAt40 - ghostMvOneThetaClockSince40,
        "SAFE: ThetaClockLib keeps pausedFor inside the open stretch");

    bool keeperCall = e.msg.sender == ghostMvKeeper && id == ghostMvCurrencyIdOne;
    bool terminated = ghostMvOneCurrencyTerminated;
    _MetaVifi.theta@withrevert(e, id);
    bool thetaReads = !lastReverted;

    _MetaVifi.removeLiquidity@withrevert(e, id, owner, 0, 0);
    bool reverted = lastReverted;

    assert(keeperCall && (terminated || thetaReads) => !reverted,
        "the keeper's payout returns at the core wherever the hook pays: terminated, or with theta readable");
}
