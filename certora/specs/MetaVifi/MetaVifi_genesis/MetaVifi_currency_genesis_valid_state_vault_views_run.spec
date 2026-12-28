// Entry file for fifteen genesis invariants, the vault's views answered free and the set-once setters out. Own file: the twin.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_solo.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// Every preserved block's start state is the grounded one: the lane's mode setup without the currency zeroing.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyGenesisModeUnzeroed();
}

// UNSAFE: conf cuts expansion, contraction from every property

// SCOPE: currency_genesis_valid_state_vault_views.conf's exclude_method leaves out setFactory, setKeeper and setVault,
// so a pass here shows each invariant preserved by all functions but these three (and expansion, contraction, as the
// shipped conf cuts them). The scene's setup binds all three pointers (TRUSTED, setupMetaVifi in
// setup/MetaVifi_base.spec), so each setter reverts on its first line (VaultAlreadySet, FactoryAlreadySet,
// KeeperAlreadySet), and its vacuity check read Verified in currency_genesis_valid_state.conf.
// The first binding, on an unwired core, is the deploy's: MV-RC-60..62
// (rcMvTheFirst{Vault,Factory,Keeper}BindingReturnsOnAnUnwiredCore) reach it, MV-RV-133
// (rvMvABinderRefusesTheZeroAddress) refuses the zero address; all Verified. The once-set
// refusal itself has a rule for each setter, in reverts_binders_once_set.conf.
// currency_genesis_valid_state.conf still runs the same invariants on the same doors with the views unmodelled.
// MV-VS-107 (thetaFloorIsPositiveForAnyId) is not here: its sanity checks passed, so the setters have a
// path for it; currency_genesis_valid_state_theta_floor_vault_views.conf runs it with the views alone.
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
use invariant thetaFloorOnlyOnRegisteredForAnyId;
use invariant registeredThetaFloorAtLeastTheCoreBoundForAnyId;
