// Entry file for a conversion of excess headroom in a pause, from one start. Own file: that start.

import "MetaVifi_reachability.spec";
import "../setup/core/MetaVifi_registered_yesterday_definitions.spec";
import "../setup/core/MetaVifi_real_unread_limits_definitions.spec";

// ==================== Definitions ====================

// NGN a day after its registration: 100,000 USDC in escrow behind 50,000 redemption tokens, over a cap of 1.5. The
// Guardian paused the whole protocol an hour ago for a day, and a caller with no role converts.
override function setupMetaVifiValidState(env e) {
    setupMvRegisteredYesterday(e, MV_YESTERDAY_CALL_AT() - 3600 + 86400);
    mvRealUnreadLimits();
    mvRealHolder(e.msg.sender);
}

// ==================== Properties ====================

// NOTE: The rule as written, over the setup above; the shared setup takes any start.
use rule rcMvConvertExcessHeadroomRunsWhilePaused;
