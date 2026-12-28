// Entry file for a Curator's defend after the Allocator spent its daily cap, from one start. Own file: that start.

import "MetaVifi_high_level.spec";
import "../setup/core/MetaVifi_hub_push_spent_cap_point_definitions.spec";
import "../setup/core/MetaVifi_real_unread_limits_definitions.spec";

// The setup word for word, then the core an hour after the Allocator spent its cap, and a Curator who calls.
override function setupMetaVifiValidState(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiInvariants(e);
    mvSpentCapCurrency(e, ghostMvCurrencyIdOne);
    mvSpentCapBooks();
    mvSpentCapPools();
    mvSpentCapWindow(e);
    mvSpentCapRegistration(e);
    mvRealFiatHolders();
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
    require(MV_HELD_ONLY_BY(ghostMvOneCurrencyRt, _MetaVifi, _MetaVifi.poolManager()),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostVifiGovernanceIsCurator[e.msg.sender], "SCOPE: the caller is a Curator, the claim's own case");
    require(e.msg.value == 0, "SAFE: the call takes no ether");
}

// NOTE: The rule as written, over the setup above; the rule's own run file takes any start.
use rule hlMvACuratorsDefendChargesNothingToTheWindow;
