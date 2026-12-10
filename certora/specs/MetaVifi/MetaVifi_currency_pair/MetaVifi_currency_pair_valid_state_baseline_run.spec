// Entry file for the pair invariants; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "MetaVifi_currency_pair_valid_state.spec";
import "../setup/currency/MetaVifi_currency_pair_solo.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// Every preserved block's start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// The ledger group.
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
