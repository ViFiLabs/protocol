// The theta clock's paused time inside its open stretch. Own file: the valid state's file is in 213 confs.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-VS-41a: while below, a theta clock's paused time fits inside its open stretch; above, it is zero.
invariant thetaClockPausedTimeWithinOpenStretch(env e)
    (ghostMvOneThetaClockBelow
        => ghostMvOneThetaClockPausedFor40 <= ghostMvOneThetaClockPauseStartedAt40 - ghostMvOneThetaClockSince40)
    && (!ghostMvOneThetaClockBelow => ghostMvOneThetaClockPausedFor40 == 0)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant stretchStartNotAfterNow(e);
        requireInvariant pauseStartNotBeforeStretchStart(e);
        requireInvariant pauseStartNotAfterNow(e);
        requireInvariant unsettledPauseStartIffBelowFloor(e);
        requireInvariant belowFloorImpliesOpenBreach(e);
    }
}
