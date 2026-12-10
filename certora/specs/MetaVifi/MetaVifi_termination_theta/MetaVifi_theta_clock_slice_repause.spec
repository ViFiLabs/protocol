// A pause change keeps the breach time a clock has earned. Own file: it runs on the repause harness alone.

using ThetaClockLibRepauseHarness as _ThetaClockRepause;

methods {
    function _ThetaClockRepause.breachTime(uint256, uint256, uint256) external returns (uint256) envfree;
}

// MV-UT-115: a pause change keeps the breach time a clock has earned, whatever the new deadlines.
// NOTE: Runs a copy of the core's pause step, checked equal to the source by script; faults in the original stay out.
rule utMvAPauseChangeKeepsTheBreachTimeEarned(env e, uint256 t, uint256 cOld, uint256 gOld, uint256 cNew,
    uint256 gNew) {
    uint256 earned = _ThetaClockRepause.breachTime(t, cOld, gOld);

    _ThetaClockRepause.repause(e, t, cOld, gOld);

    assert(_ThetaClockRepause.breachTime(t, cNew, gNew) == earned,
        "at the change the breach time reads the same under the new deadlines");
}
