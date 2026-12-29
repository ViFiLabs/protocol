// Who may change the date format and the source age of a currency's bound proof request. Own file: a new rule only.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";

// --- variable_transitions ---

// OZ-VT-04: a bound request's date format and source age change only when the gate registers one.
// UNSAFE: drops a URL prefix over 128 bytes
rule vtOzSourceDatePolicyMovesOnlyWhenTheGateRegistersARequest(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } {
    env eFunc;
    SETUP_FULL_OZ(e, eFunc);

    DataTypes.SourceDateFormat formatBefore;
    uint64 maxSourceAgeBefore;
    formatBefore, maxSourceAgeBefore = _OracleZk.sourceDatePolicy(e, ghostOzCurrencyId);

    f(eFunc, args);

    DataTypes.SourceDateFormat formatAfter;
    uint64 maxSourceAgeAfter;
    formatAfter, maxSourceAgeAfter = _OracleZk.sourceDatePolicy(e, ghostOzCurrencyId);

    bool policyMoved = formatAfter != formatBefore || maxSourceAgeAfter != maxSourceAgeBefore;
    bool byTheGatesRegistration = eFunc.msg.sender == _OracleZk.gate()
        && f.selector == sig:registerProofRequest(bytes32, DataTypes.RateProofRequestParams).selector;

    assert(policyMoved => byTheGatesRegistration,
        "only the gate's registration moves a bound request's date format or source age");
}
