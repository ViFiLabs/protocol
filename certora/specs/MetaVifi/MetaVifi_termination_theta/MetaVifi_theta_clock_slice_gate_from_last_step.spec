// The termination gate's release, counted from the clock's last step. Own file: a rule restated from its first form.

import "../setup/termination/MetaVifi_theta_clock_slice_definitions.spec";

// MetaVifi.terminationPending's gate is shut while twice the breach time is at least the grace window; time above
// the floor runs the saved total down at half rate from the last lift, which is never after the clock's last step.

// --- high_level ---

// MV-HL-95b: a clock back above its floor with no termination due releases the gate a grace window after its last step.
// NOTE: The gate as MetaVifi.terminationPending states it: the breach time times 2 at least the whole window.
rule hlMvARecoveredClockReleasesTheWholeWindowGateOneGraceWindowAfterItsLastStep(env e, bool b1, bool b2, uint256 t0,
    uint256 t1, uint256 t2, uint256 t3, uint256 grace)
{
    require(_ThetaClock.below() => _ThetaClock.breachedAt() != 0, "PROVED: belowFloorImpliesOpenBreach");
    require(_ThetaClock.breachedAt() == 0 => _ThetaClock.belowFor() == 0, "PROVED: noBreachRecordHasNoTimeBelow");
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

// MV-RC-113e: after a dip and a lift, a clock can be back above its floor a window past the lift, none ever due.
// NOTE: The recovered clock rule's premise, reached after a dip and a lift: the first step dips, the second lifts.
rule rcMvADipAndALiftCanRecoverTheClockOneGraceWindowPastTheLiftWithNoTerminationDue(env e, uint256 t0, uint256 t1,
    uint256 t2, uint256 t3, uint256 grace)
{
    require(_ThetaClock.below() => _ThetaClock.breachedAt() != 0, "PROVED: belowFloorImpliesOpenBreach");
    require(_ThetaClock.breachedAt() == 0 => _ThetaClock.belowFor() == 0, "PROVED: noBreachRecordHasNoTimeBelow");
    require(_ThetaClock.belowFor() < grace,
        "SCOPE: a saved total under the window, so the clock's last lift did not end a due stretch");
    require(grace >= 2, "SCOPE: a grace window whose half is a positive breach time");
    require(_ThetaClock.since() <= t0 && t0 <= t1 && t1 <= t2 && t2 <= t3, "SAFE: the clock's time runs forward");
    require(_ThetaClock.breachTime(t0, 0, 0) * 2 >= grace && !_ThetaClock.due(t0, 0, 0, grace),
        "SCOPE: at t0 the breach total holds the gate shut and no termination is due");

    require(!_ThetaClock.due(t1, 0, 0, grace), "SCOPE: no termination comes due before the dip");
    _ThetaClock.step(e, true, t1, 0, 0, grace);
    bool notDueAfterTheDip = !_ThetaClock.due(t1, 0, 0, grace) && !_ThetaClock.due(t2, 0, 0, grace);
    _ThetaClock.step(e, false, t2, 0, 0, grace);

    satisfy(notDueAfterTheDip && !_ThetaClock.due(t2, 0, 0, grace) && t3 > t2 + grace && !_ThetaClock.below(),
        "a clock that dipped and lifted is back above its floor more than a window after the lift, none due");
}
