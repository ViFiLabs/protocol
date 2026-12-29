// A venue's gain step raises only its own watermark, by the gain. Own file: the step harness without the step order setup.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_mark_steps_definitions.spec";

// --- high_level ---

// MV-HL-273: a venue's gain step raises its own watermark by exactly the gain it books.
rule hlMvTheGainStepRaisesItsVenuesWatermarkByItsGain(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking)
{
    mathint markBefore = _WaterfallMark.watermarkOf(venue);

    uint256 y;
    uint256 newAU;
    y, newAU = _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(_WaterfallMark.watermarkOf(venue) == markBefore + y, "a gain step raises its venue's watermark by its gain");
}

// MV-HL-273a: a venue's gain step moves no other venue's watermark.
rule hlMvTheGainStepMovesNoOtherVenuesWatermark(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking, address other)
{
    mathint otherBefore = _WaterfallMark.watermarkOf(other);

    _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(other != venue => _WaterfallMark.watermarkOf(other) == otherBefore,
        "a gain step leaves every other venue's watermark where it was");
}
