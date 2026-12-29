// Entry file for the genesis transition rules; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "MetaVifi_currency_genesis_variable_transitions.spec";
import "../setup/currency/MetaVifi_currency_genesis_solo.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// Every rule's start state is the grounded one: the lane's mode setup without the currency zeroing.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyGenesisModeUnzeroed();
}

// UNSAFE: conf cuts expansion, contraction from every property
use rule vtMvRegisteredCurrencyKeepsItsTermsForAnyId;
use rule vtMvRegisteredCurrencysThetaFloorMovesOnlyThroughSetThetaMin;
use rule vtMvRegisteredCurrencysAlphaBpsMovesOnlyThroughSetAlphaBps;
use rule vtMvRegistryListOnlyGrows;
