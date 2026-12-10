// The helper functions of the OracleGate LinkedOracleZk valid state spec, which imports this file.

// On the fix's chain the accepted print can be ahead of the stored one, since a rebind deletes the stored print,
// so the stored-print invariant is not required here; the chain's valid-state run reads it.
function requireOracleGateLinkedOracleZkInvariants(env e) {
    requireOracleGateInvariants(e);
    requireOracleZkInvariants(e);
}

function setupOracleGateLinkedOracleZkValidState(env e) {
    setupOracleGateLinkedOracleZk(e);
    requireOracleGateLinkedOracleZkInvariants(e);
}

function SETUP_GZ(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupOracleGateLinkedOracleZk(e);
}

function SETUP_CORE_GZ(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupOracleGateLinkedOracleZkCore(e);
}

// The gate library's filter and induction setup as the joint scene runs them (the gate's own scene defines its pair).
definition EXCLUDED_FUNCTION_VS_OG(method f) returns bool = EXCLUDED_FUNCTION_GZ(f);
function SETUP_VS_OG(env e, env eFunc) {
    SETUP_CORE_GZ(e, eFunc);
}
