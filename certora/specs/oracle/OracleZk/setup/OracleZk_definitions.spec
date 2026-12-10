// The helper functions of the OracleZk valid state spec, which imports this file.

function requireOracleZkInvariants(env e) {
    requireInvariant printWithARateCarriesItsSignedTime(e);
    requireInvariant boundRequestCarriesAParametersHash(e);
    requireInvariant boundRequestVerifierHasCode(e);
    requireInvariant reentrancyGuardRestsNotEntered(e);
    requireInvariant printEpochNotAfterTheVerifiersCurrentEpoch(e);
}

function setupOracleZkValidState(env e) {
    setupOracleZk(e);
    requireOracleZkInvariants(e);
}

function SETUP_OZ(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupOracleZk(e);
}

function SETUP_CORE_OZ(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupOracleZkCore(e);
}

function SETUP_FULL_OZ(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupOracleZk(e);
    requireOracleZkInvariants(e);
}
