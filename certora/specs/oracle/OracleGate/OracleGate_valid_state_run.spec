// Entry file for the gate's invariants, OracleZk and governance as models. Own file: the real OracleZk's scene must not inherit them.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

use invariant registeredBandAtLeastMinimum;
use invariant registeredBandAtMostMaximum;
use invariant registeredMoveBudgetAtLeastMinimum;
use invariant registeredMoveBudgetAtMostMaximum;
use invariant registeredObservationAgeAtLeastMinimum;
use invariant registeredObservationAgeAtMostMaximum;
use invariant registeredMoveWindowAtLeastMinimum;
use invariant registeredMoveWindowAtMostMaximum;
use invariant registeredStalenessAgeAtLeastMinimum;
use invariant registeredStalenessAgeAtMostMaximum;
use invariant registeredStalenessAgeExceedsObservationAge;
use invariant startedWindowImpliesPositiveRate;
use invariant acceptanceNotAfterNow;
use invariant registeredAcceptanceAboveEnvFloor;
use invariant acceptedPublicationNotAfterAcceptance;
use invariant acceptedPrintObservedWithinLongestAgeOfAcceptance;
use invariant registeredAcceptanceBeforeWindowEnd;
use invariant registeredWindowEndWithinLongestWindowOfNow;
use invariant spentMoveBudgetAtMostLargestBudget;
use invariant spentMoveBudgetImpliesAnAcceptedPrint;
use invariant unregisteredCurrencyHasAnEmptyRow;
use invariant acceptedAndPendingRatesInsideTheAdmittedRange;
