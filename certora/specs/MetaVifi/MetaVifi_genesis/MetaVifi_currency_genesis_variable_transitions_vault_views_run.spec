// Entry file for the registered terms rules, the vault's views answered free and the set-once setters out.
// Own file: the twin.

import "MetaVifi_currency_genesis_variable_transitions.spec";
import "../setup/currency/MetaVifi_currency_genesis_solo.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// Every rule's start state is the grounded one: the lane's mode setup without the currency zeroing.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyGenesisModeUnzeroed();
}

// UNSAFE: conf cuts expansion, contraction from every property

// SCOPE: currency_genesis_variable_transitions_vault_views.conf's exclude_method leaves out setFactory, setKeeper and
// setVault, so a pass here shows the rules on all functions but these three (and expansion, contraction, as the
// shipped conf cuts them). The scene's setup binds all three pointers (TRUSTED, setupMetaVifi in
// setup/MetaVifi_base.spec), so each setter reverts on its first line (VaultAlreadySet, FactoryAlreadySet,
// KeeperAlreadySet), and its vacuity check read Verified in currency_genesis_variable_transitions.conf.
// The first binding, on an unwired core, is the deploy's: MV-RC-60..62
// (rcMvTheFirst{Vault,Factory,Keeper}BindingReturnsOnAnUnwiredCore) reach it, MV-RV-133
// (rvMvABinderRefusesTheZeroAddress) refuses the zero address; all Verified. The once-set
// refusal itself has a rule for each setter, in reverts_binders_once_set.conf.
// currency_genesis_variable_transitions.conf still runs the same rules on the same doors with the views unmodelled.
use rule vtMvRegisteredCurrencyKeepsItsTermsForAnyId;
use rule vtMvRegisteredCurrencysThetaFloorMovesOnlyThroughSetThetaMin;
use rule vtMvRegisteredCurrencysAlphaBpsMovesOnlyThroughSetAlphaBps;
