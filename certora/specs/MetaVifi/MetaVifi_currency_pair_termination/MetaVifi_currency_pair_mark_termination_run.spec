// Entry file for the pair invariants at the mark and termination calls. Own file: each run verifies one entry file.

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

// The ledger group.
// UNSAFE: conf cuts addLiquidity from every property
// UNSAFE: conf cuts the USDC cover to setOtcPrices
// UNSAFE: markYield is outside the USDC cover; WaterfallLib says it may clear an empty venue's watermark unbooked
// UNSAFE: writeDown is outside the USDC cover, see the rule's own limit on it
use invariant reservationWithinFloatAcrossCurrencies;
use invariant custodySlackNonNegativeAcrossCurrencies;
use invariant liveHeadroomNonNegativeForEachCurrency;
use invariant redemptionSupplyIsPositionPlusParkedForEachCurrency;
use invariant parkedFiatHeldForEachCurrency;
use invariant redemptionHeldOnlyByCoreAndPoolForEachCurrency;
use invariant poolRedemptionIsPositionForEachCurrency;

// The termination group.
use invariant terminatedHasLockedRateForEachCurrency;
use invariant lockedRateImpliesTerminatedForEachCurrency;
use invariant terminatedHasNoParkedRedemptionForEachCurrency;
use invariant terminatedHasNoHubForEachCurrency;
use invariant terminatedHasNoVaultFeesForEachCurrency;
