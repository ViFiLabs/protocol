// After a move budget retune, poke never turns down a print at the accepted rate for the budget. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- high_level ---

// OG-HL-27: after a move budget retune, poke never turns down a print at the accepted rate for the budget.
rule hlOgAMoveBudgetRetuneNeverBlocksAnUnchangedPrint(env e, uint64 value) {
    setupOracleGateValidState(e);

    _OracleGate.setMoveBudgetBps(e, ghostOgCurrencyId, value);

    mathint printRate = ogPrintRate();
    mathint acceptedRate = ghostOgAcceptedRate128;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(printRate == acceptedRate => reason != DataTypes.RejectReason.MOVE_BUDGET,
        "an unchanged print is never refused for the budget");
}
