// A band stays within its move budget, yet a fresh window can refuse a print for the budget. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// OG-VS-24: a registered currency's band never exceeds its move budget per window.
invariant registeredBandWithinMoveBudget(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardBandBps64 <= ghostOgGuardMoveBudgetBps64
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// --- reachability ---

// OG-RC-17: a print can be refused for the move budget in a fresh window.
rule rcOgAnInBandPrintCanBeRefusedForTheBudgetInAFreshWindow(env e) {
    setupOracleGateValidState(e);
    require(to_mathint(e.block.timestamp) >= ghostOgWindowEnd64, "SCOPE: a fresh window, nothing spent in it yet");

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(reason == DataTypes.RejectReason.MOVE_BUDGET, "an in-band print is refused for the budget, nothing spent");
}
