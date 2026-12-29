// What the Allocator may still spend from the hub in its window, over the core without the airlock and swap models.

import "../../MetaVifi_state/MetaVifi_valid_state.spec";
import "MetaVifi_solo.spec";
import "MetaVifi_baseline_cuts.spec";
import "MetaVifi_high_level_definitions.spec";
import "MetaVifi_reverts_definitions.spec";

// What the Allocator may still spend from the hub in its window: the defend cap at the call less the window's spend.
function mvDefendAllowance(env e) returns mathint {
    return mvDefendCap(e) - mvDefendSpentAt(e);
}
