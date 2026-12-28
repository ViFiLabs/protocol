// Entry file for the pair's custody invariant at the five payers. Own file: it answers the venue payout in one step.

import "MetaVifi_currency_pair_valid_state_baseline_run.spec";
import "../setup/venues/MetaVifi_ayc_fund_exactly_paid.spec";

// UNSAFE: conf cuts all but claimFiat, claimRent, drawFloat, collectManagerFee, contraction

use invariant custodySlackNonNegativeAcrossCurrencies;

// The run spec's mode override, repeated here: an override binds only in the verify spec. Every preserved block's
// start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}
