// After a move budget retune, poke never turns down a print at the live rate for the budget. Own file: by topic only.

import "OracleGate_valid_state_band_within_budget.spec";
import "OracleGate_valid_state_pending_order.spec";
import "setup/OracleGate_fixed_row_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- high_level ---

// OG-HL-27a: right after a move budget retune, same block, poke never refuses a live-rate print for the budget.
// NOTE: The live rate is the one rate() serves, a matured waiting print included, which poke then measures from.
rule hlOgAMoveBudgetRetuneNeverBlocksAPrintAtTheLiveRate(env e, uint64 value) {
    setupOracleGateFixedValidState(e);

    _OracleGate.setMoveBudgetBps(e, ghostOgCurrencyId, value);

    mathint printRate = ogPrintRate();
    mathint liveRate = _OracleGate.rate(e, ghostOgCurrencyId);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(printRate == liveRate => reason != DataTypes.RejectReason.MOVE_BUDGET,
        "a print at the live rate is never refused for the budget");
}
