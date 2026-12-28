// Entry file for the swap refusal rule on a closed currency's real pool; adds no rule. Own file: that start.

import "MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec";
import "setup/MetaVifi_LinkedssAMMHook_closed_pool_swap_definitions.spec";

// ==================== Definitions ====================

// The scene's valid-state setup word for word, then the start of one sale on the closed currency's stable pool.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    setupMsClosedPoolSwapStart(e);
}

// The call's key is the key the hook is bound to, as v4's dispatch hands it.
override function setupMetaVifiLinkedssAMMHookCallKey(PoolIdLibrary.PoolKey key) {
    setupMetaVifiLinkedssAMMHookSwapKey(key);
}

// UNSAFE: the curve is asked about one sale, 1,000 fiat tokens, and answers by the pool's own formula
override function ySsAMMMathCVL(uint256 x, uint256 dInvariant, uint256 a) returns uint256 {
    ghostSsAMMMathHits = ghostSsAMMMathHits + 1;
    return msClosedSwapOtherReserve(x, dInvariant, a);
}

// ==================== Properties ====================

// NOTE: The rule as written, over the three functions above; properties_swap_refusal_admitted.conf takes any swap.
use rule rvMsAStableSwapRefusesATerminatedCurrency;
