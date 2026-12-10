// Entry file for the fresh window rule with waiting prints; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "OracleGate_properties_fresh_window_budget.spec";
import "OracleGate_valid_state_band_within_budget.spec";
import "OracleGate_valid_state_pending_order.spec";
import "setup/OracleGate_fixed_row_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// The core setup the rule below starts from, with the fixed row's four proved facts on top.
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
}

// Runs the fresh window's budget rule as written, under the facts, the band within the budget among them.
use rule hlOgAnInBandPrintInAFreshWindowIsNeverRefusedForTheBudget;
