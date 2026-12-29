// Entry file for two loss-step lemmas, each venue's principal answered. Own file: the principal twin.

import "MetaVifi_waterfall_slice_step_order.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_principal.spec";

// The fixed loss step reads a venue's principal(); unmodelled, the call is an AUTO havoc row. Here it is one free
// answer per venue in each rule, the waterfall slice's model, as the covered loss step's principal twin reads it.
use rule hlMvTheLossStepNeverRaisesAHubAFeeShareOrTheFloat;
use rule hlMvTheLossStepNeverRaisesAWatermark;
use rule hlMvTheLossStepLeavesEveryOtherWatermark;
