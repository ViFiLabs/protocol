// The fixed clock's saved total and dip step. Own file: by topic only; it could join theta_clock_slice_fixed.

import "MetaVifi_theta_clock_slice_answers.spec";
import "../setup/termination/MetaVifi_theta_clock_slice_fixed_definitions.spec";

// The theta clock slice's dip step restated for the fixed clock, whose every lift saves at most one grace window.

// --- valid_state ---

// MV-VS-121: the fixed clock's saved total stays within the grace window the core passes to every step.
invariant mvTheSavedTotalStaysWithinTheGraceWindow(uint256 window)
    _ThetaClockAnswers.belowFor() <= window
    {
        preserved step(bool belowNow, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) with (env e) {
            require(grace == window, "SAFE: the core passes its one immutable grace window to every step");
        }
    }

// --- unit_tests ---

// MV-UT-24a: on the fixed clock, a step into a stretch below after time above is never due at that step.
rule utMvAStepIntoAStretchBelowIsNeverDueOnTheFixedClock(env e, uint256 t, uint256 cUntil, uint256 gUntil,
    uint256 grace)
{
    requireInvariant mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder();
    requireInvariant mvAnOpenRecordKeepsAStretchStart();
    requireInvariant mvTheSavedTotalStaysWithinTheGraceWindow(grace);
    require(grace > 0, "SAFE: the core's constructor keeps the grace window positive");
    require(_ThetaClockAnswers.breachedAt() != 0 && !_ThetaClockAnswers.below()
        && t - _ThetaClockAnswers.since() < grace, "SCOPE: a curing record that this step does not clear");
    require(t > _ThetaClockAnswers.since(), "SCOPE: some time above the floor before the step");

    _ThetaClockAnswers.step(e, true, t, cUntil, gUntil, grace);
    bool dueAfter = _ThetaClockAnswers.due(e, t, cUntil, gUntil, grace);

    assert(!dueAfter, "no close falls due at the step that starts the dip");
}
