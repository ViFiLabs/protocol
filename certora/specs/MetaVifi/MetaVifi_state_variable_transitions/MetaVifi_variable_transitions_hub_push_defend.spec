// Whether a hub push raises the defend allowance. Own file: the core without the airlock and swap models.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/core/MetaVifi_reverts_definitions.spec";

// What the Allocator may still spend from the hub in its window: the defend cap at the call less the window's spend.
function mvDefendAllowance(env e) returns mathint {
    return mvDefendCap(e) - mvDefendSpentAt(e);
}

// MV-VT-30: a hub push never raises the Allocator's remaining defend allowance in its window.
rule vtMvAHubPushNeverRaisesTheAllocatorsDefendAllowance(env e, bytes32 id, uint256 amount) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    mathint before = mvDefendAllowance(e);

    _MetaVifi.pushToHub(e, id, amount);

    assert(mvDefendAllowance(e) <= before, "a push leaves the Allocator no more to defend with in its window");
}

// MV-RC-77: a hub push can raise the Allocator's remaining defend allowance in its window.
rule rcMvAHubPushCanRaiseTheAllocatorsDefendAllowance(env e, bytes32 id, uint256 amount) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    mathint before = mvDefendAllowance(e);

    _MetaVifi.pushToHub(e, id, amount);

    satisfy(mvDefendAllowance(e) > before, "a push can lift what the Allocator may still spend from the hub");
}
