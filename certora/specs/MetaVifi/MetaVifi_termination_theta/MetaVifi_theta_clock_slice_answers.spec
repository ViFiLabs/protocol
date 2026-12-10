// Below its floor a clock has an open record; its times keep order. Own file: its own harness; the fixed clock files import it.

import "../setup/termination/MetaVifi_theta_clock_answers_definitions.spec";

// The theta clock's breach time as the vault's termination gate reads it, against a revert: the clock's own steps and
// pause changes keep the times it subtracts in order.

// --- valid_state ---

// MV-VS-120: a clock below its floor has an open record, and an open record's stretch start is never zero.
invariant mvAnOpenRecordKeepsAStretchStart()
    (_ThetaClockAnswers.below() => _ThetaClockAnswers.breachedAt() != 0)
    && (_ThetaClockAnswers.breachedAt() != 0 => _ThetaClockAnswers.since() != 0)
    {
        preserved step(bool belowNow, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) with (env e) {
            require(t != 0, "SAFE: the core steps the clock at block.timestamp, which is past zero");
        }
    }

// MV-VS-119: a theta clock keeps the times its breach time subtracts in order, its settled pause in its stretch.
// NOTE: Below its floor: the cut recovery's start, the stretch's and the pause start in order; above it, all three 0.
invariant mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder()
    (_ThetaClockAnswers.below() => _ThetaClockAnswers.heldSince() <= _ThetaClockAnswers.since()
        && _ThetaClockAnswers.since() <= _ThetaClockAnswers.pauseStartedAt()
        && _ThetaClockAnswers.pausedFor() + _ThetaClockAnswers.since() <= _ThetaClockAnswers.pauseStartedAt())
    && (!_ThetaClockAnswers.below() => _ThetaClockAnswers.heldSince() == 0 && _ThetaClockAnswers.pausedFor() == 0
        && _ThetaClockAnswers.pauseStartedAt() == 0)
    {
        preserved step(bool belowNow, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) with (env e) {
            requireInvariant mvAnOpenRecordKeepsAStretchStart();
            require(t >= _ThetaClockAnswers.since() && t >= _ThetaClockAnswers.pauseStartedAt() && t <= max_uint40,
                "SAFE: the core steps the clock at block.timestamp, after its every earlier write, within 40 bits");
        }
        preserved repause(uint256 t, uint256 cOld, uint256 gOld) with (env e) {
            require(t >= _ThetaClockAnswers.since() && t >= _ThetaClockAnswers.pauseStartedAt() && t <= max_uint40,
                "SAFE: the core settles a pause at block.timestamp, after the clock's every write, within 40 bits");
        }
    }
