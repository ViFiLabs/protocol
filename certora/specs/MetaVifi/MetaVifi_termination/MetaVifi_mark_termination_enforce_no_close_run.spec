// Entry file for an enforced termination that leaves its currency open, from one start. Own file: that start.

import "MetaVifi_mark_termination_enforce_close_report_reach.spec";
import "../setup/core/MetaVifi_registered_yesterday_definitions.spec";

// ==================== Definitions ====================

// NGN a day after its registration, its stable pool at the full depth of the Issuer's seed, so theta is far above its
// floor. Nobody ever paused, and the core's keeper calls.
override function setupMetaVifiValidState(env e) {
    setupMvRegisteredYesterday(e, 0);
    require(e.msg.sender == ghostMvKeeper, "SCOPE: the core's keeper calls");
}

// ==================== Properties ====================

// NOTE: The rule as written, over the setup above; the shared setup takes any start.
use rule rcMvAnEnforcedTerminationCanReturnOnAnotherReport;
