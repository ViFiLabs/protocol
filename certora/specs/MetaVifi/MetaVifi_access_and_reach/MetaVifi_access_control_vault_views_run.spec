// Entry file for eleven access rules, the vault's views answered free and the set-once setters out. Own file: the twin.

import "MetaVifi_access_control.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// UNSAFE: conf cuts expansion, contraction from every property

// SCOPE: access_control_vault_views.conf's exclude_method leaves out setFactory, setKeeper and setVault, so a pass here
// shows each rule on all functions but these three (and expansion, contraction, as the shipped conf cuts them). The
// scene's setup binds all three pointers (TRUSTED, setupMetaVifi in setup/MetaVifi_base.spec), so each setter reverts
// on its first line (VaultAlreadySet, FactoryAlreadySet, KeeperAlreadySet), and its vacuity
// check read Verified in access_control.conf. The first binding, on an unwired core, is
// the deploy's: MV-RC-60..62 (rcMvTheFirst{Vault,Factory,Keeper}BindingReturnsOnAnUnwiredCore) reach it, MV-RV-133
// (rvMvABinderRefusesTheZeroAddress) refuses the zero address; all Verified. The once-set
// refusal itself has a rule for each setter, in reverts_binders_once_set.conf.
// access_control.conf still runs the same rules on the same doors with the views unmodelled.
// MV-AC-06 (acMvOnlyTheGovernanceMovesTheOtcPremiumLimit) is not here: it ended in a Timeout, not on this vacuity.
use rule acMvOnlyTheGovernanceMovesTheProtocolPause;
use rule acMvOnlyTheGovernanceMovesACurrencysPause;
use rule acMvOnlyTheGovernanceMovesATerminationCosign;
use rule acMvOnlyTheGovernanceMovesAVenuesListing;
use rule acMvOnlyTheGovernanceMovesAVenuesExposureCap;
use rule acMvOnlyTheGovernanceMovesTheOtcFiatFloor;
use rule acMvOnlyTheGovernanceMovesTheDefendSpend;
use rule acMvOnlyTheVaultMovesTheReservation;
use rule acMvOnlyTheVaultFillsTheManagerPurse;
use rule acMvOnlyTheGovernanceDrainsTheManagerPurse;
use rule acMvFloatGrowsOnlyByTheVaultOrTheGovernance;
