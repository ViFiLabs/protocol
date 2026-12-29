// Entry file for the positive theta floor invariant, the vault's views answered free. Own file: the twin.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_solo.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// Every preserved block's start state is the grounded one: the lane's mode setup without the currency zeroing.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyGenesisModeUnzeroed();
}

// UNSAFE: conf cuts expansion, contraction from every property

// NOTE: no setter is left out here. MV-VS-107 ended Verified with 4 AUTO rows in currency_genesis_valid_state.conf
// and its sanity checks passed, so only the vault's two views stand between it and a verdict.
// currency_genesis_valid_state.conf still runs it with the views unmodelled; this twin moves nothing.
use invariant thetaFloorIsPositiveForAnyId;
