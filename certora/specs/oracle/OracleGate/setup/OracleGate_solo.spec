// OracleGate on its own: the OracleZk it reads and binds and the governance its doors ask are models.

import "OracleGate_base.spec";
import "../../OracleZk/setup/OracleZk_cvl.spec";
import "../../../shared/models/VifiGovernance_cvl.spec";

// The pins on the models, read at the pinned currency of the gate's own OracleZk; the governance model needs none.
// Reached from setupOracleGate through the override of setupOracleGateModels that every conf's spec carries.
function setupOracleGateNeighbours() {
    setupOracleZkCvl(_OracleGate.zk(), ghostOgCurrencyId);
}

// The library's filter and induction setup as this scene runs them; the joint scene defines its own pair.
definition EXCLUDED_FUNCTION_VS_OG(method f) returns bool = EXCLUDED_FUNCTION_OG(f);
function SETUP_VS_OG(env e, env eFunc) {
    SETUP_CORE_OG(e, eFunc);
}
