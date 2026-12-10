// Entry file for the genesis invariants; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_solo.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// Every preserved block's start state is the grounded one: the lane's mode setup without the currency zeroing.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyGenesisModeUnzeroed();
}

// UNSAFE: conf cuts expansion, contraction from every property
use invariant listedCurrencyRegisteredForAnyId;
use invariant registeredCurrencyListedForAnyId;
use invariant registeredCurrencyHasThetaFloorForAnyId;
use invariant unregisteredCurrencyNotPausedForAnyId;
use invariant unregisteredCurrencyNotCosignedForAnyId;
use invariant unregisteredCurrencyHasNoDefendSpendForAnyId;
use invariant unregisteredCurrencyHasNoDefendWindowForAnyId;
use invariant unregisteredCurrencyHasNoOtcLimitForAnyId;
use invariant unregisteredCurrencyHasNoRetentionFloorForAnyId;
use invariant unregisteredCurrencyHasNoRedemptionFloorForAnyId;
use invariant unregisteredCurrencyHasNoRentIndexForAnyId;
use invariant unregisteredCurrencyHasNoBreachRecordForAnyId;
use invariant currencyIdsUniqueForAnyId;
use invariant thetaFloorIsPositiveForAnyId;
use invariant thetaFloorOnlyOnRegisteredForAnyId;
use invariant registeredThetaFloorAtLeastTheCoreBoundForAnyId;
