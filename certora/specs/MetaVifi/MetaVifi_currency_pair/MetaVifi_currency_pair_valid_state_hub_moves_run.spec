// Entry file for two pair invariants at the hub moves. Own file: a scene where pushToHub and pullFromHub run as code.

import "MetaVifi_currency_pair_valid_state.spec";
import "../setup/currency/MetaVifi_currency_pair_solo.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";
import "../setup/core/MetaVifi_cw3_multi_partial.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts all but pushToHub, pullFromHub

// Every preserved block's start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// Both hub moves stay in the induction: here the core calls their own bodies.
override definition HUB_MOVE_DOOR_MV(method f) returns bool = false;

use invariant reservationWithinFloatAcrossCurrencies;
use invariant custodySlackNonNegativeAcrossCurrencies;
