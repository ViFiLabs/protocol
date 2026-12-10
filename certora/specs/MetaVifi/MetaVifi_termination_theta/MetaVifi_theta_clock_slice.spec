// When termination is due as a breach opens and cures. Own file: by topic only; it could join theta_clock_slice_saved_total.

import "../setup/termination/MetaVifi_theta_clock_slice_definitions.spec";
import "../setup/termination/MetaVifi_theta_clock_slice_step_hook_definitions.spec";

// MV-UT-12: termination is never due at the step that opens a breach record.
rule utMvTheOpeningStepIsNeverDue(env e, bool below, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) {
    require(_ThetaClock.breachedAt() == 0 => _ThetaClock.belowFor() == 0, "PROVED: noBreachRecordHasNoTimeBelow");
    require(grace > 0, "SAFE: the core's constructor keeps the grace window positive");

    bool opened = _ThetaClock.step(e, below, t, cUntil, gUntil, grace);
    bool dueAfter = _ThetaClock.due(t, cUntil, gUntil, grace);

    assert(opened => !dueAfter, "a record opened at this step does not make the close due");
}

// MV-UT-24: while a breach record cures, a step into a stretch below after time above is never due at that step.
rule utMvAStepIntoAStretchBelowIsNeverDue(env e, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) {
    require(grace > 0, "SAFE: the core's constructor keeps the grace window positive");
    setupThetaClockStepStart(grace);
    require(_ThetaClock.breachedAt() != 0 && !_ThetaClock.below() && t - _ThetaClock.since() < grace,
        "SCOPE: a curing record that this step does not clear");
    require(_ThetaClock.since() >= _ThetaClock.breachedAt()
        && _ThetaClock.belowFor() <= _ThetaClock.since() - _ThetaClock.breachedAt(),
        "SAFE: ThetaClockLib's step keeps since at or past breachedAt, and the time below within that span");
    require(_ThetaClock.clock.heldSince == 0,
        "SAFE: ThetaClockLib's step zeroes heldSince as a stretch below ends, so a recovery holds none");
    require(t > _ThetaClock.since(), "SCOPE: some time above the floor before the step");

    _ThetaClock.step(e, true, t, cUntil, gUntil, grace);
    bool dueAfter = _ThetaClock.due(t, cUntil, gUntil, grace);

    assert(!dueAfter, "no close falls due at the step that starts the dip");
}

// --- reachability ---

// MV-RC-39: a step into a stretch below the floor, after some time above it, can carry a saved breach time.
rule rcMvAStepIntoAStretchBelowCanCarryBreachTime(env e, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) {
    require(grace > 0, "SCOPE: the core's constructor keeps the grace window nonzero");
    setupThetaClockStepStart(grace);
    require(_ThetaClock.breachedAt() != 0 && !_ThetaClock.below() && t - _ThetaClock.since() < grace,
        "SCOPE: a curing record that this step does not clear");
    require(_ThetaClock.since() >= _ThetaClock.breachedAt()
        && _ThetaClock.belowFor() <= _ThetaClock.since() - _ThetaClock.breachedAt(),
        "SCOPE: ThetaClockLib's step keeps since at or past breachedAt, and the time below within that span");
    require(_ThetaClock.clock.heldSince == 0,
        "SCOPE: ThetaClockLib's step zeroes heldSince as a stretch below ends, so a recovery holds none");
    require(t > _ThetaClock.since(), "SCOPE: some time above the floor before the step");

    _ThetaClock.step(e, true, t, cUntil, gUntil, grace);

    satisfy(_ThetaClock.breachTime(t, cUntil, gUntil) > 0, "the dip can start with breach time carried in");
}
