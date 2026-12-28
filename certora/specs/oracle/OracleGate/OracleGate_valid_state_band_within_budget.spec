// A band stays within its move budget. Own file: by topic only.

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
