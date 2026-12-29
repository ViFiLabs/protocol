// Entry file for the parked fiat invariant, one mark function per conf. Own file: the per-function runs.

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

// markYield and realizeForLoss run here, the doors mark_termination_valid_state_ledger.conf left open at its cap;
// the other external functions run in that conf.

// SCOPE: each conf names ONE external function by its "method" key; a pass covers that function alone
use invariant parkedFiatHeld;
