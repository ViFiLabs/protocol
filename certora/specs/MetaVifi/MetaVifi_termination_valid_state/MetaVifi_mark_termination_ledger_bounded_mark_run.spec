// Entry file for the ledger invariants at the mark calls, the mark's float bounded. Own file: one entry file per run.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3_bounded_mark.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// The ledger group.
// UNSAFE: conf cuts addLiquidity from every property
// UNSAFE: conf cuts the USDC cover to declareTermination, enforceTermination
use invariant reservationWithinFloat;
// UNSAFE: the mark inside these calls never raises the float, and moves no book and no venue's watermark
use invariant custodySlackNonNegative;
use invariant liveHeadroomNonNegative;
use invariant redemptionSupplyIsPositionPlusParked;
use invariant parkedFiatHeld;
use invariant redemptionHeldOnlyByCoreAndPool;
use invariant poolRedemptionIsPosition;
