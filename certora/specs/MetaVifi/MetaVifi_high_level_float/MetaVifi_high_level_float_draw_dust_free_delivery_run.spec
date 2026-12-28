// The draw past the float above the dust, with the draw's top-up of idle USDC answered free. Own file: that answer.

import "MetaVifi_high_level_float_draw_dust.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

methods {
    // SAFE: any friction, no venue pull; drawFloat's DrawExceedsMax check decides the refusal before the top-up
    function WaterfallLib._deliverable(address, DataTypes.AycRegistry storage, mapping(address => uint256) storage,
        uint256 amount) internal returns (uint256) => hlMvDeliverableFreeCVL(amount);
}

function hlMvDeliverableFreeCVL(uint256 amount) returns uint256 {
    uint256 friction;
    return friction;
}

// NOTE: The rule as written. The refusal reads aU and the loss alone, so a free top-up cannot hide it. With the pull
// cut nothing writes a venue: the rule and the draw read one loss. The reach keeps the code's top-up, in its own conf.
use rule hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused;
