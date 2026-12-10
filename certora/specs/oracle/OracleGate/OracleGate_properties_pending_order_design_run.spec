// Entry file for the gate's design rules under the print order, from admitted rates. Own file: that start.

import "OracleGate_properties.spec";
import "OracleGate_properties_budget_retune.spec";
import "OracleGate_valid_state_band_within_budget.spec";
import "OracleGate_valid_state_pending_order.spec";
import "setup/OracleGate_fixed_row_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// The core setup every rule below starts from: the fixed row's four proved facts, and the accepted and the waiting
// rate inside the gate's admitted range, a proved invariant of the valid state.
override function setupOracleGateCore(env e) {
    setupEnv(e);
    setupBoundariesOracleGate();
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    require(_OracleGate.zk() != 0 && _OracleGate.zk() != _OracleGate,
        "TRUSTED: the constructor deploys the OracleZk, a contract other than this one");
    require(ghostOgCurrencyId != to_bytes32(0),
        "SCOPE: registerCurrency refuses the zero id, so a registered currency is nonzero");
    setupOracleGateModels();
    requireOracleGateFixedRowFacts(e);
    requireInvariant acceptedAndPendingRatesInsideTheAdmittedRange(e);
}

// Five design rules, their reds read from starts the fixed gate reaches.
use rule hlOgPokeReportsAcceptanceExactlyWhenItTakesANewPrint;
use rule hlOgRejectedPrintChangesNothing;
use rule hlOgAMoveBudgetRetuneNeverBlocksAnUnchangedPrint;
use rule stOgWindowAdvancedWithoutAnAcceptanceStartsUnspent;
use rule rvOgSetMoveBudgetBpsRevertsIffRefusedOrOutsideTheCaps;
