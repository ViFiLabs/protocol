// Entry file for the pair's USDC cover at the raise and the terminations. Own file: it bounds the mark's float.

import "../MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec";
import "../setup/currency/MetaVifi_currency_pair_mark_termination_solo.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";
import "../setup/core/MetaVifi_cw3_multi_bounded_mark.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";
import "../setup/termination/MetaVifi_mark_termination_raise_watermark_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// Every preserved block's start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// UNSAFE: the mark inside these calls never raises the float, and moves no book and no venue's watermark
// UNSAFE: conf cuts all but realizeForLoss, declareTermination, enforceTermination
use invariant custodySlackNonNegativeAcrossCurrencies;
