// Entry file for the two reaches of a refusal for the move budget, from an admitted start. Own file: that start.

import "OracleGate_properties.spec";
import "OracleGate_valid_state_band_within_budget.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// The core setup both rules below start from, with two proved invariants on top: the band within the move budget,
// and the accepted and the waiting rate inside the gate's admitted range.
override function setupOracleGateCore(env e) {
    setupEnv(e);
    setupBoundariesOracleGate();
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    require(_OracleGate.zk() != 0 && _OracleGate.zk() != _OracleGate,
        "TRUSTED: initialize creates the OracleZk proxy, a contract other than this one");
    require(ghostOgCurrencyId != to_bytes32(0),
        "SCOPE: registerCurrency refuses the zero id, so a registered currency is nonzero");
    setupOracleGateModels();
    requireInvariant registeredBandWithinMoveBudget(e);
    requireInvariant acceptedAndPendingRatesInsideTheAdmittedRange(e);
}

// Runs the two reaches as written, from a band and rates the code admits.
use rule rcOgPokeCanRejectAPrintPastTheMoveBudget;
use rule rcOgAPrintPastTheBudgetCanBeAcceptedInALaterWindow;
