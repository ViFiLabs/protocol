// Entry file for the vault claim's step and the terminated books' steps, principal answered. Own file: the twin.

import "MetaVifi_waterfall_slice_step_order_claim.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_principal.spec";

// The fixed loss step reads a venue's principal(); unmodelled, the call is an AUTO havoc row. Here it is one free
// answer per venue in each rule, the waterfall slice's model, as the loss step lemmas' principal twin reads it.
use rule utMvTheLossStepReturnsAShortfallOnlyPastTheVaultClaim;
use rule utMvTheLossStepLeavesATerminatedCurrencysBooksAlone;
use rule utMvTheGainStepLeavesATerminatedCurrencysBooksAlone;
