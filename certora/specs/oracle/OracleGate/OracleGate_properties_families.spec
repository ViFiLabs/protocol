// A call governance does not allow completes only at poke; an allowed caller can bind a proof request. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// The gate's governed external functions in one rule: a call the governance refuses completes only at the one
// external function open to all.

// --- access_control ---

// OG-AC-04: outside an upgrade, poke, open to all, is the only call that completes when governance refuses the caller.
// NOTE: upgradeToAndCall answers to the core's upgrader, not to governance, and is out of the scene.
// NOTE: Each governed external function has its admit, iff or reach rule, bindProofRequest's below.
rule acOgACallTheGovernanceRefusesCompletesOnlyAtPoke(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    bool allowed = ogGovernanceAllows(e.msg.sender, f.selector);

    f@withrevert(eFunc, args);
    bool completed = !lastReverted;

    assert(completed && !allowed => f.selector == sig:poke(bytes32).selector,
        "a call the governance refuses completes only at poke");
}

// --- reachability ---

// OG-RC-19: a caller the governance allows can bind a proof request for the registered currency.
rule rcOgAnAllowedCallerCanBindAProofRequest(env e, DataTypes.RateProofRequestParams request) {
    setupOracleGateValidState(e);

    address zk = _OracleGate.zk();
    bool allowed = ogGovernanceAllows(e.msg.sender,
        sig:bindProofRequest(bytes32, DataTypes.RateProofRequestParams).selector);
    mathint bindsBefore = ghostOzCvlRegisterCount[zk][ghostOgCurrencyId];

    _OracleGate.bindProofRequest(e, ghostOgCurrencyId, request);

    mathint bindsAfter = ghostOzCvlRegisterCount[zk][ghostOgCurrencyId];

    satisfy(allowed && bindsAfter == bindsBefore + 1, "an allowed caller can bind a proof request");
}
