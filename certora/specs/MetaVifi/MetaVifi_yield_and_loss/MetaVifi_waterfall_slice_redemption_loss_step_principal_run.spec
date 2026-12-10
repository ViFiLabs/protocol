// Entry file for one loss step's cover of a live escrow, each venue's principal answered. Own file: the twin.

import "MetaVifi_waterfall_slice_redemption_loss_step.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_principal.spec";

// The fixed loss step reads a venue's principal(); unmodelled, the call is an AUTO havoc row. Here it is one free
// answer per venue in each rule, the waterfall slice's model, as the shortfall twin beside it reads it.
use rule utMvTheLossStepKeepsALiveEscrowOverTheRedemptionSupply;
