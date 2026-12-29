// The termination gate's release, counted from the clock's last step. Own file: a rule restated from its first form.

import "../setup/termination/MetaVifi_theta_clock_slice_definitions.spec";

// MetaVifi.terminationPending's gate is shut while twice the breach time is at least the grace window; time above
// the floor runs the saved total down at half rate from the last lift, which is never after the clock's last step.

// --- high_level ---

// MV-HL-95b: a recovered clock stops holding a termination pending one grace window after its last step.
// NOTE: The gate as MetaVifi.terminationPending states it: the breach time times 2 at least the whole window.
// UNSAFE: only the breach time part of terminationPending is checked, over two clock steps with no pause
// UNSAFE: we assume an open breach record below the floor, no saved time with none; we lose clocks breaking either
// UNSAFE: its example is a borrowed one second dip, an 8 second window, read, not run; we lose other dips
rule hlMvARecoveredClockReleasesTheWholeWindowGateOneGraceWindowAfterItsLastStep(env e, bool b1, bool b2, uint256 t0,
    uint256 t1, uint256 t2, uint256 t3, uint256 grace)
{
    require(_ThetaClock.below() => _ThetaClock.breachedAt() != 0,
        "UNSAFE: a clock below its floor has an open breach record (MV-VS-28, undecided on the MetaVifi scene)");
    require(_ThetaClock.breachedAt() == 0 => _ThetaClock.belowFor() == 0,
        "UNSAFE: with no breach record a clock saves no time below (MV-VS-31, undecided on the MetaVifi scene)");
    require(_ThetaClock.belowFor() < grace,
        "SCOPE: a saved total under the window, so the clock's last lift did not end a due stretch");
    require(grace >= 2, "SCOPE: a grace window whose half is a positive breach time");
    require(_ThetaClock.since() <= t0 && t0 <= t1 && t1 <= t2 && t2 <= t3, "SAFE: the clock's time runs forward");
    require(_ThetaClock.breachTime(t0, 0, 0) * 2 >= grace && !_ThetaClock.due(t0, 0, 0, grace),
        "SCOPE: at t0 the breach total holds the gate shut and no termination is due");

    require(!_ThetaClock.due(t1, 0, 0, grace), "SCOPE: no termination comes due before the first step");
    _ThetaClock.step(e, b1, t1, 0, 0, grace);
    bool notDueAfterTheFirstStep = !_ThetaClock.due(t1, 0, 0, grace) && !_ThetaClock.due(t2, 0, 0, grace);
    _ThetaClock.step(e, b2, t2, 0, 0, grace);

    assert(notDueAfterTheFirstStep && !_ThetaClock.due(t2, 0, 0, grace) && t3 > t2 + grace && !_ThetaClock.below()
        => _ThetaClock.breachTime(t3, 0, 0) * 2 < grace,
        "a recovered clock's breach total no longer shuts the gate one window after its last step");
}

// --- reachability ---

// MV-RC-113e: a clock can be recovered a grace window past a lift, no termination ever due.
// NOTE: The recovered clock rule's premise, reached after a dip and a lift: the first step dips, the second lifts.
// UNSAFE: we assume an open breach record below the floor, no saved time with none; we lose clocks breaking either
rule rcMvADipAndALiftCanRecoverTheClockOneGraceWindowPastTheLiftWithNoTerminationDue(env e, uint256 t0, uint256 t1,
    uint256 t2, uint256 t3, uint256 grace)
{
    require(_ThetaClock.below() => _ThetaClock.breachedAt() != 0,
        "UNSAFE: a clock below its floor has an open breach record (MV-VS-28, undecided on the MetaVifi scene)");
    require(_ThetaClock.breachedAt() == 0 => _ThetaClock.belowFor() == 0,
        "UNSAFE: with no breach record a clock saves no time below (MV-VS-31, undecided on the MetaVifi scene)");
    require(_ThetaClock.belowFor() < grace,
        "SCOPE: a saved total under the window, so the clock's last lift did not end a due stretch");
    require(grace >= 2, "SCOPE: a grace window whose half is a positive breach time");
    require(_ThetaClock.since() >= _ThetaClock.breachedAt()
        && _ThetaClock.belowFor() <= _ThetaClock.since() - _ThetaClock.breachedAt(),
        "SCOPE: ThetaClockLib's step keeps since at or past breachedAt, and the time below within that span");
    require(!_ThetaClock.below() && _ThetaClock.clock.heldSince == 0,
        "SCOPE: a clock above its floor, with no recovery start kept: ThetaClockLib's step zeroes it at a lift");
    require(_ThetaClock.clock.pausedFor == 0 && _ThetaClock.pauseStartedAt() == 0,
        "SCOPE: no paused time kept above the floor: ThetaClockLib's step zeroes it at a lift");
    require(_ThetaClock.since() <= t0 && t0 <= t1 && t1 <= t2 && t2 <= t3, "SAFE: the clock's time runs forward");
    require(t1 < t2, "SCOPE: the dip lasts some time");
    require(_ThetaClock.breachTime(t0, 0, 0) * 2 >= grace && !_ThetaClock.due(t0, 0, 0, grace),
        "SCOPE: at t0 the breach total holds the gate shut and no termination is due");

    require(!_ThetaClock.due(t1, 0, 0, grace), "SCOPE: no termination comes due before the dip");
    _ThetaClock.step(e, true, t1, 0, 0, grace);
    bool notDueAfterTheDip = !_ThetaClock.due(t1, 0, 0, grace) && !_ThetaClock.due(t2, 0, 0, grace);
    _ThetaClock.step(e, false, t2, 0, 0, grace);

    satisfy(notDueAfterTheDip && !_ThetaClock.due(t2, 0, 0, grace) && t3 > t2 + grace && !_ThetaClock.below(),
        "a clock that dipped and lifted is back above its floor more than a window after the lift, none due");
}
