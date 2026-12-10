// A clock step keeps the saved breach total in the grace window. Own file: by topic only; it could join theta_clock_slice.

import "../setup/termination/MetaVifi_theta_clock_slice_definitions.spec";

// MV-UT-201: a clock step never takes the saved breach total past the grace window from a total within it.
rule utMvThetaStepKeepsTheSavedTotalWithinTheWindow(env e, bool below, uint256 t, uint256 cUntil, uint256 gUntil,
    uint256 grace)
{
    require(grace > 0, "SAFE: the core's constructor keeps the grace window positive");
    require(_ThetaClock.belowFor() <= grace, "SCOPE: a saved total within the window");

    _ThetaClock.step(e, below, t, cUntil, gUntil, grace);

    assert(_ThetaClock.belowFor() <= grace, "the saved total stays within the window");
}

// MV-UT-24b: while a breach record cures, the saved total in the window, a dip after time above is never due.
// NOTE: The saved total is capped at the window, as the fixed clock keeps it; the fix runs it down over time above.
rule utMvAStepIntoAStretchBelowAfterTimeAboveIsNeverDue(env e, uint256 t, uint256 cUntil, uint256 gUntil,
    uint256 grace)
{
    require(grace > 0, "SAFE: the core's constructor keeps the grace window positive");
    require(_ThetaClock.breachedAt() != 0 && !_ThetaClock.below() && t - _ThetaClock.since() < grace,
        "SCOPE: a curing record that this step does not clear");
    require(_ThetaClock.since() > 0 && t > _ThetaClock.since() && _ThetaClock.belowFor() <= grace,
        "SCOPE: time spent above, the saved total in the window");

    _ThetaClock.step(e, true, t, cUntil, gUntil, grace);
    bool dueAfter = _ThetaClock.due(t, cUntil, gUntil, grace);

    assert(!dueAfter, "a step into a stretch below the floor is not due at that step");
}
