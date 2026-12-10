// Entry file for the gate's clock invariants, OracleZk and governance as models. Own file: each run verifies one entry file.

import "OracleGate_valid_state_fixed_clocks.spec";
import "setup/OracleGate_solo.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

use invariant pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature;
use invariant acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance;
use invariant registeredAcceptanceBeforeWindowEndUnlessTheWindowEnded;
