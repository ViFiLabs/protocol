// Entry file for the USDC cover at the yield mark and the raise. Own file: it bounds the mark and cuts the raise.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3_bounded_mark.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";
import "../setup/termination/MetaVifi_mark_termination_raise_watermark_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// UNSAFE: the mark inside these calls never raises the float, and moves no book and no venue's watermark
// UNSAFE: conf cuts all but markYield, realizeForLoss
use invariant custodySlackNonNegative;
