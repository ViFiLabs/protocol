// No core refusal of a Guarantor payout the hook makes, terminated or theta readable. Own file: it omits its siblings' high level import.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reverts ---

// MV-RV-163: once the hook pays a Guarantor, the core refuses only if theta cannot be read.
// NOTE: The owner's pending shares are taken under 2^255, which no rule proves; a ripe owner's side is the hook's rule.
// UNSAFE: the hook is a model that always pays; only zero minimum amounts are checked
rule rvMvTheCoreAddsNoRefusalToAGuarantorPayout(env e, bytes32 id, address owner) {
    SETUP_MV(e, e);
    // The core's payout event (GuarantorLib.removeLiquidity) writes the burnt shares as a signed number, under 2^255
    require(ghostSsCvlPendingShares256[ghostMvOneCurrencySsammKeyHooks][owner] < 2^255,
        "UNSAFE: the owner's pending shares stay under 2^255, a bound no rule proves");
    // For a closed currency the core refuses its own ssAMM hook as the caller (TerminationLib._syncTheta)
    require(ghostMvKeeper != ghostMvOneCurrencySsammKeyHooks,
        "TRUSTED: the deploy binds as the keeper its own VifiKeeper contract, not the ssAMM hook");
    requireInvariant stretchStartNotAfterNow(e);
    requireInvariant heldStartNotAfterStretchStart(e);
    requireInvariant breachTimeWithinTheRecordsAge(e);
    requireInvariant pauseStartNotAfterNow(e);
    requireInvariant pauseStartNotBeforeStretchStart(e);
    requireInvariant thetaClockPausedTimeWithinOpenStretch(e);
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

// MV-RV-163a: a live currency's Guarantor payout goes through only if theta can be read after it.
// NOTE: MV-RV-163's condition terminated || thetaReads, broken. The core's theta sync after the hook's payout
// (MetaVifi.removeLiquidity, TerminationLib._syncTheta) reads theta at the paid-out state, so the rule reads theta
// after the call: a payout that returns for a live currency leaves theta readable.
// UNSAFE: only payouts asked with zero minimum amounts are checked
rule rvMvALiveCurrencysPayoutRefusesWhereThetaDoesNotReadAfterIt(env e, bytes32 id, address owner) {
    SETUP_MV(e, e);
    requireInvariant stretchStartNotAfterNow(e);
    requireInvariant heldStartNotAfterStretchStart(e);
    requireInvariant breachTimeWithinTheRecordsAge(e);
    requireInvariant pauseStartNotAfterNow(e);
    requireInvariant pauseStartNotBeforeStretchStart(e);
    requireInvariant thetaClockPausedTimeWithinOpenStretch(e);
    // While below, the final clock keeps the paused time inside the open stretch (step, _startBelow, repause)
    require(ghostMvOneThetaClockBelow
        => ghostMvOneThetaClockPausedFor40 <= ghostMvOneThetaClockPauseStartedAt40 - ghostMvOneThetaClockSince40,
        "SAFE: ThetaClockLib keeps pausedFor inside the open stretch");

    bool live = !ghostMvOneCurrencyTerminated;

    _MetaVifi.removeLiquidity@withrevert(e, id, owner, 0, 0);
    bool reverted = lastReverted;
    _MetaVifi.theta@withrevert(e, id);
    bool thetaReadsAfter = !lastReverted;

    assert(live && !reverted => thetaReadsAfter, "a live currency's payout returns only where theta reads after it");
}
