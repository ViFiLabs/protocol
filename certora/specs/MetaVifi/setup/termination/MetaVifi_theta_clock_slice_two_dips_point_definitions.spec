// A clock from its empty record through five days below the floor, two above, two below and four above.

import "MetaVifi_theta_clock_slice_definitions.spec";

// The client's grace window, seven days (config.toml, grace_window = 604800).
definition MV_CLIENT_GRACE_WINDOW() returns uint256 = 604800;

// The day the clock first reads below its floor, and the days after it.
definition MV_TWO_DIPS_DAY(mathint day) returns uint256 = require_uint256(1798070400 + day * 86400);

// The clock before any breach, as an accepted currency's clock starts: every field zero.
function requireThetaClockNeverStepped() {
    require(_ThetaClock.clock.breachedAt == 0 && _ThetaClock.clock.since == 0 && _ThetaClock.clock.heldSince == 0
        && _ThetaClock.clock.belowFor == 0 && _ThetaClock.clock.pausedFor == 0
        && _ThetaClock.clock.pauseStartedAt == 0 && !_ThetaClock.clock.below,
        "SCOPE: a clock no step has moved yet, its storage empty");
}

// The first dip on day 0 and its lift on day 5, both steps run by the library's code.
function setupThetaClockAfterOneDip(env e) {
    requireThetaClockNeverStepped();
    _ThetaClock.step(e, true, MV_TWO_DIPS_DAY(0), 0, 0, MV_CLIENT_GRACE_WINDOW());
    _ThetaClock.step(e, false, MV_TWO_DIPS_DAY(5), 0, 0, MV_CLIENT_GRACE_WINDOW());
}
