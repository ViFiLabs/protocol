// Entry file for the variable transition rules; adds no rule. Own file: each run verifies one entry file.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts expansion, contraction from every property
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
use rule vtMvTerminatedEscrowFallsAtMostByTheBurnedValue;
use rule vtMvTerminatedParkedFiatRisesOnlyBySweep;
use rule vtMvCoreUsdcLeavesOnlyThroughItsPayouts;
use rule rcMvSweepCanRaiseATerminatedCurrencysParkedFiat;
