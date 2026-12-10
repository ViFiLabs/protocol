// Entry file for three pair ledger invariants at the doors a Timeout left open, one door per conf. Own file: the per-door twins.

import "MetaVifi_currency_pair_valid_state.spec";
import "../setup/currency/MetaVifi_currency_pair_solo.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// Every preserved block's start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// UNSAFE: conf cuts expansion, contraction from every property

// SCOPE: each conf on this runner names ONE door by its "method" key, so a pass shows the invariant preserved by that
// door alone. The doors are the ones currency_pair_valid_state_ledger.conf left open when it timed out at 75 min
// (all 33 asserts Verified in each):
//   - MV-VS-84 redemptionSupplyIsPositionPlusParkedForEachCurrency: the sanity checks of claimFiat and claimRent.
//   - MV-VS-86 redemptionHeldOnlyByCoreAndPoolForEachCurrency: the sanity checks of listAdapter and setThetaMin.
//   - MV-VS-87 poolRedemptionIsPositionForEachCurrency: collectManagerFee's sanity check.
// The other doors are covered by those shipped legs, not here. That run reads setKeeper, setVault and setFactory
// vacuous there for MV-VS-84 and MV-VS-87 only; for MV-VS-86 it names no setter leg, only the two open doors above.
// A row may be filled only door by door: the shipped conf's Verified legs plus each
// door's twin here, never from one twin alone. MV-VS-82 is not here: it has its own per-door confs (the _custody_
// ones). The confs (currency_pair_valid_state_ledger_open_<door>.conf): claim_fiat and claim_rent, MV-VS-84;
// list_adapter and set_theta_min, MV-VS-86; collect_manager_fee, MV-VS-87.
use invariant redemptionSupplyIsPositionPlusParkedForEachCurrency;
use invariant redemptionHeldOnlyByCoreAndPoolForEachCurrency;
use invariant poolRedemptionIsPositionForEachCurrency;
