// A hub push after the Allocator spent its whole defend cap. Own file: its first rule is expected to fail.

import "../setup/core/MetaVifi_hub_push_defend_definitions.spec";
import "../setup/core/MetaVifi_hub_push_spent_cap_point_definitions.spec";

// --- high_level ---

// MV-HL-114b: once the daily cap is spent, a hub push never raises the Allocator's defend allowance.
// UNSAFE: one currency an hour after the Allocator spent its whole cap, one 4,000 USDC push; we lose other starts
rule hlMvAHubPushNeverRaisesASpentDefendAllowance(env e, bytes32 id) {
    setupMvHubPushAfterASpentCap(e, id);
    mathint before = mvDefendAllowance(e);

    _MetaVifi.pushToHub(e, id, MV_SPENT_CAP_PUSH());

    assert(mvDefendAllowance(e) <= before, "a push leaves the Allocator no more to defend with in its window");
}

// --- reachability ---

// MV-RC-77a: a hub push can let the Allocator spend 1,000 USDC past its spent daily cap.
// UNSAFE: one currency an hour after the Allocator spent its whole cap, one 4,000 USDC push; we lose other starts
rule rcMvAHubPushCanReopenASpentDefendAllowance(env e, bytes32 id) {
    setupMvHubPushAfterASpentCap(e, id);
    mathint before = mvDefendAllowance(e);

    _MetaVifi.pushToHub(e, id, MV_SPENT_CAP_PUSH());
    mathint after = mvDefendAllowance(e);
    _MetaVifi.deployHubToHeadroom(e, id, 1000000000);

    satisfy(before == 0 && after == 1000000000 && ghostMvAU256 == 15625000000
        && ghostMvOneCurrencyHU256 == 8000000000 && ghostMvOneCurrencySU256 == 136000000000
        && ghostMvOneDefendSpentOf256 == 36000000000 && ghostMvOneDefendWindowStartOf256 == 1794960000,
        "nothing left before the push, 1,000 USDC after it, and the core takes that spend in the same window");
}
