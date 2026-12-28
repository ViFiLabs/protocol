// The fixed clock's breach time and record. Own file: by topic only; it could join theta_clock_slice_fixed_dip.

import "MetaVifi_theta_clock_slice_answers.spec";
import "../setup/termination/MetaVifi_theta_clock_slice_fixed_definitions.spec";

// The theta clock slice's claims restated for the fixed clock: a net breach total, saved when a stretch below ends
// and capped at the grace window, run down at half rate above the floor, the record cleared when it reaches zero.

// --- high_level ---

// MV-HL-158a: below the floor, a theta clock's breach time stands still while either pause runs.
// NOTE: Below the floor only: above it, the fixed clock runs its saved total down through a pause.
rule hlMvBreachTimeHoldsWhileAPauseRunsBelowTheFloor(uint256 t1, uint256 t2, uint256 cUntil, uint256 gUntil) {
    requireInvariant mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder();
    requireInvariant mvAnOpenRecordKeepsAStretchStart();
    require(_ThetaClockAnswers.below(), "SCOPE: a stretch below the floor");
    mathint until = cUntil > gUntil ? cUntil : gUntil;
    require(_ThetaClockAnswers.pauseStartedAt() <= t1 && t1 <= t2 && t2 <= until,
        "SCOPE: both times lie in the counted span of a running pause");

    uint256 breachAtFirst = _ThetaClockAnswers.breachTime(t1, cUntil, gUntil);
    uint256 breachAtLater = _ThetaClockAnswers.breachTime(t2, cUntil, gUntil);

    assert(breachAtLater == breachAtFirst, "below the floor the breach time is the same at both moments of a pause");
}

// MV-HL-160a: a breach record clears only when its net breach time reads zero.
rule hlMvARecordClearsOnlyAtAZeroBreachTime(env e, bool below, uint256 t, uint256 cUntil, uint256 gUntil,
    uint256 grace)
{
    requireInvariant mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder();
    requireInvariant mvAnOpenRecordKeepsAStretchStart();
    uint256 recordBefore = _ThetaClockAnswers.breachedAt();
    uint256 breachBefore = _ThetaClockAnswers.breachTime(t, cUntil, gUntil);

    bool opened = _ThetaClockAnswers.step(e, below, t, cUntil, gUntil, grace);
    bool recordLeft = recordBefore != 0 && (_ThetaClockAnswers.breachedAt() == 0 || opened);

    assert(recordLeft => breachBefore == 0, "a record clears only once its net breach time reads zero");
}

// MV-HL-229a: a dip that starts and ends at one timestamp keeps the recovery it interrupted.
rule hlMvADipWithinOneTimestampKeepsTheRecovery(env e, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) {
    requireInvariant mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder();
    requireInvariant mvAnOpenRecordKeepsAStretchStart();
    require(_ThetaClockAnswers.breachedAt() != 0 && !_ThetaClockAnswers.below()
        && _ThetaClockAnswers.breachTime(t, cUntil, gUntil) > 0,
        "SCOPE: a curing record the dip's first step does not clear");
    uint256 holdStart = _ThetaClockAnswers.since();
    uint256 savedBefore = _ThetaClockAnswers.belowFor();

    _ThetaClockAnswers.step(e, true, t, cUntil, gUntil, grace);
    _ThetaClockAnswers.step(e, false, t, cUntil, gUntil, grace);

    assert(_ThetaClockAnswers.since() == holdStart && _ThetaClockAnswers.belowFor() == savedBefore,
        "a dip within one timestamp keeps the recovery it interrupted and the total it saved");
}

// MV-HL-230a: with no pause, the saved total gains a dip's length, capped at the grace window.
rule hlMvADipAddsItsLengthToTheSavedTotal(env e, uint256 t1, uint256 t2, uint256 cUntil, uint256 gUntil,
    uint256 grace)
{
    requireInvariant mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder();
    requireInvariant mvAnOpenRecordKeepsAStretchStart();
    require(_ThetaClockAnswers.breachedAt() != 0 && !_ThetaClockAnswers.below()
        && _ThetaClockAnswers.breachTime(t1, cUntil, gUntil) > 0,
        "SCOPE: a curing record the dip's first step does not clear");
    require(t1 < t2, "SCOPE: the lift comes after the dip");
    require(cUntil <= t1 && gUntil <= t1, "SCOPE: neither pause runs during the dip");
    uint256 savedAtDip = _ThetaClockAnswers.breachTime(t1, cUntil, gUntil);

    _ThetaClockAnswers.step(e, true, t1, cUntil, gUntil, grace);
    _ThetaClockAnswers.step(e, false, t2, cUntil, gUntil, grace);

    mathint expected = savedAtDip + (t2 - t1);
    assert(to_mathint(_ThetaClockAnswers.belowFor()) == (expected < to_mathint(grace) ? expected : to_mathint(grace)),
        "the saved total rises by the dip's own seconds, after the recovery it cut, up to the grace window");
}

// MV-HL-231a: a lift above the floor saves its breach time, capped at the grace window.
rule hlMvALiftSavesItsBreachTimeCappedAtTheGraceWindow(env e, uint256 t, uint256 cUntil, uint256 gUntil,
    uint256 grace)
{
    requireInvariant mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder();
    requireInvariant mvAnOpenRecordKeepsAStretchStart();
    require(_ThetaClockAnswers.below() && _ThetaClockAnswers.since() <= t,
        "SCOPE: a lift at t in a stretch below");
    require(_ThetaClockAnswers.belowFor() <= grace,
        "SAFE: the core passes its one grace window to every step, and each lift saves at most that window");
    uint256 reached = _ThetaClockAnswers.breachTime(t, cUntil, gUntil);

    _ThetaClockAnswers.step(e, false, t, cUntil, gUntil, grace);
    uint256 atLift = _ThetaClockAnswers.breachTime(t, cUntil, gUntil);

    assert(to_mathint(atLift) == (reached < grace ? to_mathint(reached) : to_mathint(grace)),
        "at the lift the breach time reads the time it reached, capped at the grace window");
}

// MV-HL-231b: after a lift, the breach time never rises while theta stays above the floor.
rule hlMvAfterALiftTheBreachTimeNeverRises(env e, uint256 t, uint256 later, uint256 cUntil, uint256 gUntil,
    uint256 grace)
{
    requireInvariant mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder();
    requireInvariant mvAnOpenRecordKeepsAStretchStart();
    require(_ThetaClockAnswers.below() && _ThetaClockAnswers.since() <= t && t <= later,
        "SCOPE: a lift at t in a stretch below, read again later");
    require(_ThetaClockAnswers.belowFor() <= grace,
        "SAFE: the core passes its one grace window to every step, and each lift saves at most that window");

    _ThetaClockAnswers.step(e, false, t, cUntil, gUntil, grace);
    uint256 atLift = _ThetaClockAnswers.breachTime(t, cUntil, gUntil);

    assert(_ThetaClockAnswers.breachTime(later, cUntil, gUntil) <= atLift,
        "after the lift the breach time never rises");
}

// MV-HL-232a: while a breach record cures, a new dip starts from the breach time then left.
rule hlMvAStepIntoAStretchBelowKeepsTheBreachTimeOnTheFixedClock(env e, uint256 t, uint256 cUntil, uint256 gUntil,
    uint256 grace)
{
    requireInvariant mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder();
    requireInvariant mvAnOpenRecordKeepsAStretchStart();
    require(_ThetaClockAnswers.breachedAt() != 0 && !_ThetaClockAnswers.below()
        && t - _ThetaClockAnswers.since() < grace,
        "SCOPE: a curing record the dip's first step does not clear");
    uint256 stopped = _ThetaClockAnswers.breachTime(t, cUntil, gUntil);

    _ThetaClockAnswers.step(e, true, t, cUntil, gUntil, grace);

    assert(_ThetaClockAnswers.breachTime(t, cUntil, gUntil) == stopped,
        "the re-dip resumes the breach time where the lift had stopped it");
}
