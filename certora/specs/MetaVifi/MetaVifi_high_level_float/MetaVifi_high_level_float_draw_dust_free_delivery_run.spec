// The draw past the float above the dust, with the core's top-up of idle USDC answered free. Own file: that answer.

import "MetaVifi_high_level_float_draw_dust.spec";

methods {
    // SAFE: any friction, no venue pull; drawFloat's DrawExceedsMax check decides the refusal before the top-up
    function MetaVifi._makeDeliverable(uint256 amount) internal returns (uint256) => hlMvDeliverableFreeCVL(amount);
}

function hlMvDeliverableFreeCVL(uint256 amount) returns uint256 {
    uint256 friction;
    return friction;
}

// NOTE: The rule as written; only the top-up changes. That check reads aU and the loss alone, so the top-up's answer
// cannot change whether a draw past the ceiling gets by. The reach keeps the code's top-up, in its own conf.
use rule hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused;
