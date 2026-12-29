// Entry file for a conversion of excess headroom by a caller with no role, from one start. Own file: that start.

import "MetaVifi_reachability.spec";
import "../setup/core/MetaVifi_registered_yesterday_definitions.spec";
import "../setup/core/MetaVifi_real_unread_limits_definitions.spec";

// ==================== Definitions ====================

// NGN a day after its registration: 100,000 USDC in escrow behind 50,000 redemption tokens, over a cap of 1.5. Nobody
// ever paused, and the caller is none of the core's keeper, factory and vault.
override function setupMetaVifiValidState(env e) {
    setupMvRegisteredYesterday(e, 0);
    mvRealUnreadLimits();
    mvRealHolder(e.msg.sender);
}

// ==================== Properties ====================

// NOTE: The rule as written, over the setup above; the shared setup takes any start.
use rule rcMvAnyCallerCanConvertExcessOverANonzeroCap;
