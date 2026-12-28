// The termination gate over two dips, from an empty clock. Own file: its first rule is expected to fail.

import "../setup/termination/MetaVifi_theta_clock_slice_two_dips_point_definitions.spec";

// The breach part of TerminationLib.terminationPending: twice the breach time is at least the grace window.
definition MV_TWO_DIPS_GATE_SHUT(mathint breachTime) returns bool = breachTime * 2 >= MV_CLIENT_GRACE_WINDOW();

// --- high_level ---

// MV-HL-95c: over two dips from an empty clock, the gate opens within one grace window.
// UNSAFE: one clock through four set steps with no pause; we lose what moves theta across its floor
rule hlMvARecoveredClockReleasesTheGateWithinOneGraceWindowFromAnEmptyClock(env e) {
    setupThetaClockAfterOneDip(e);
    bool shutOnDay5 = MV_TWO_DIPS_GATE_SHUT(_ThetaClock.breachTime(MV_TWO_DIPS_DAY(5), 0, 0));

    _ThetaClock.step(e, true, MV_TWO_DIPS_DAY(7), 0, 0, MV_CLIENT_GRACE_WINDOW());
    bool dueOnDay9 = _ThetaClock.due(MV_TWO_DIPS_DAY(9), 0, 0, MV_CLIENT_GRACE_WINDOW());
    _ThetaClock.step(e, false, MV_TWO_DIPS_DAY(9), 0, 0, MV_CLIENT_GRACE_WINDOW());

    // Day 13 is eight days after day 5, one more than the grace window.
    assert(shutOnDay5 && !dueOnDay9 && !_ThetaClock.below()
        => !MV_TWO_DIPS_GATE_SHUT(_ThetaClock.breachTime(MV_TWO_DIPS_DAY(13), 0, 0)),
        "a recovered clock's breach total no longer shuts the gate");
}

// --- reachability ---

// MV-RC-113f: two dips from an empty clock can still shut the gate eight days on, none due.
// UNSAFE: one clock through four set steps with no pause; we lose what moves theta across its floor
rule rcMvTwoDipsFromAnEmptyClockCanStillShutTheGateEightDaysOn(env e) {
    setupThetaClockAfterOneDip(e);
    mathint breachOnDay5 = _ThetaClock.breachTime(MV_TWO_DIPS_DAY(5), 0, 0);

    _ThetaClock.step(e, true, MV_TWO_DIPS_DAY(7), 0, 0, MV_CLIENT_GRACE_WINDOW());
    bool dueOnDay9 = _ThetaClock.due(MV_TWO_DIPS_DAY(9), 0, 0, MV_CLIENT_GRACE_WINDOW());
    _ThetaClock.step(e, false, MV_TWO_DIPS_DAY(9), 0, 0, MV_CLIENT_GRACE_WINDOW());
    mathint breachOnDay9 = _ThetaClock.breachTime(MV_TWO_DIPS_DAY(9), 0, 0);
    mathint breachOnDay13 = _ThetaClock.breachTime(MV_TWO_DIPS_DAY(13), 0, 0);

    // Five days, then six, then four; the gate opens below three and a half.
    satisfy(breachOnDay5 == 5 * 86400 && breachOnDay9 == 6 * 86400 && breachOnDay13 == 4 * 86400
        && !dueOnDay9 && !_ThetaClock.below() && MV_TWO_DIPS_GATE_SHUT(breachOnDay13),
        "on day 13 the breach total is still four days, and no termination was ever due");
}
