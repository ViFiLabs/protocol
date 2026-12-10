// Entry file for five pair termination invariants, the vault's views free, the setters out. Own file: the twin.

import "../MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec";
import "../setup/currency/MetaVifi_currency_pair_solo.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// Every preserved block's start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// UNSAFE: conf cuts expansion, contraction from every property

// The setup binds the vault, factory and keeper, so each setter reverts on its first line, as the binders-once-set
// rules state; currency_pair_valid_state_termination.conf runs them on every function, views unmodelled.

// SCOPE: the conf's exclude_method leaves out setFactory, setKeeper and setVault
use invariant terminatedHasLockedRateForEachCurrency;
use invariant lockedRateImpliesTerminatedForEachCurrency;
use invariant terminatedHasNoParkedRedemptionForEachCurrency;
use invariant terminatedHasNoHubForEachCurrency;
use invariant terminatedHasNoVaultFeesForEachCurrency;
