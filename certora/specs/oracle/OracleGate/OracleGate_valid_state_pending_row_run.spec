// Entry file for the waiting print invariants; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";

// The fix chain's pending row in the gate's own scene: the two invariants its valid state reads on the chain, and the
// two their charge reads, proved on their own before the rules that require them, the Curator's reset a door.

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// OG-VS-29: a waiting print is signed by its deadline, and that deadline is at or above the minimum block time.
use invariant pendingPrintSignedByItsDeadlineAboveTheFloor;

// OG-VS-30: in its own window, a waiting print's charge is part of the moves spent in that window.
use invariant pendingChargeWithinTheSpentMovesOfItsWindow;

// OG-VS-31: while no print waits, the pending row holds no charge.
use invariant pendingChargeClearWhileNothingWaits;

// OG-VS-32: a pending charge is never dated to a window ending after the current one.
use invariant pendingChargeWindowNotAfterTheCurrentWindow;
