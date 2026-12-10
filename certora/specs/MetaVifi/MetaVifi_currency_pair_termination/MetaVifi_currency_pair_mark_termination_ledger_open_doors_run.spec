// Entry file for six pair ledger invariants at the mark doors a Timeout left open, one door per conf. Own file: the per-door twins.

import "../MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec";
import "../setup/currency/MetaVifi_currency_pair_mark_termination_solo.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// Every preserved block's start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// UNSAFE: conf cuts addLiquidity from every property

// SCOPE: each conf on this runner names ONE door by its "method" key, so a pass shows the invariants preserved by that
// door alone. The doors are the ones currency_pair_mark_termination_valid_state_ledger.conf left open when it timed
// out at 75 min: for MV-VS-81, 83, 84, 85, 86 and 87 the base and all six doors' asserts
// read Verified; open: the sanity checks of markYield and realizeForLoss. The other doors are covered by those
// shipped legs, not here. A row may be filled only door by door: the shipped conf's Verified legs plus each door's
// twin here, never from one twin alone. MV-VS-82 is not here: it has its own per-door confs (the _custody_ ones).
// The confs (currency_pair_mark_termination_valid_state_ledger_open_<door>.conf): mark_yield, markYield;
// realize_for_loss, realizeForLoss; each runs all six invariants.
use invariant reservationWithinFloatAcrossCurrencies;
use invariant liveHeadroomNonNegativeForEachCurrency;
use invariant redemptionSupplyIsPositionPlusParkedForEachCurrency;
use invariant parkedFiatHeldForEachCurrency;
use invariant redemptionHeldOnlyByCoreAndPoolForEachCurrency;
use invariant poolRedemptionIsPositionForEachCurrency;
