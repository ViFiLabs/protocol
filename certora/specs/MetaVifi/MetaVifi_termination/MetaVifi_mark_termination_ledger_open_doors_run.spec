// Entry file for three core ledger invariants, one mark function per conf. Own file: the per-function runs.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// UNSAFE: conf cuts addLiquidity from every property

// markYield and realizeForLoss run all three invariants, declareTermination only redemptionHeldOnlyByCoreAndPool;
// the other external functions run in mark_termination_valid_state_ledger.conf.

// SCOPE: each conf names ONE external function by its "method" key; a pass covers that function alone
use invariant reservationWithinFloat;
use invariant custodySlackNonNegative;
use invariant redemptionHeldOnlyByCoreAndPool;
