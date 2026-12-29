// Entry file for thirteen variable transition rules, vault views free, the set-once setters out. Own file: the twin.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// UNSAFE: conf cuts expansion, contraction from every property

// The setup binds the vault, factory and keeper, so each setter reverts on its first line, as the binders-once-set
// rules state; variable_transitions.conf runs them on the same functions, views unmodelled.

use rule vtMvTerminatedEscrowNeverRises;
use rule vtMvTerminatedRentBookNeverRises;
use rule vtMvTerminatedCurrencyIssuesNoTokens;
use rule vtMvTerminatedRedemptionSupplyAndPositionHold;
use rule vtMvReservationMovesOnlyThroughItsVaultCalls;
use rule vtMvFloatRisesOnlyByADepositOrAHubPull;
use rule vtMvManagerPurseMovesOnlyThroughItsFees;
use rule vtMvRegisteredCurrencyKeepsItsTerms;
use rule vtMvRegisteredCurrencyThetaFloorMovesOnlyThroughSetThetaMin;
use rule vtMvWiringIsSetOnce;
use rule vtMvCosignIsNeverCleared;
use rule vtMvRampNeverMoves;
use rule vtMvCoreUsdcLeavesOnlyThroughItsPayouts;
