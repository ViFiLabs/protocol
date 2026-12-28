// Entry file for the retired-epoch reach, the pending row as its writers leave it. Own file: that premise.

import "OracleGate_LinkedOracleZk_properties_retired_epoch_reach.spec";
import "setup/OracleGate_LinkedOracleZk_pending_row_admitted_definitions.spec";

// The scene's valid-state setup word for word, then the pending row as poke, resetAnchor and _clearPending
// write it, so a run does not start from a pending print OracleZk never published.
override function setupOracleGateLinkedOracleZkValidState(env e) {
    setupOracleGateLinkedOracleZk(e);
    requireOracleGateLinkedOracleZkInvariants(e);
    requireGzPendingRowAsWritten(e);
}

// NOTE: The rule as written, over the setup above.
use rule rcGzARotationLeavesAPokeThatReturnsRefusing;
