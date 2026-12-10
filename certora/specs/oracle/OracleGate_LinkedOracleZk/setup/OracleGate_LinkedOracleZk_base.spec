import "../../../shared/env.spec";
import "../../OracleGate/setup/OracleGate_base.spec";
import "../../OracleZk/setup/OracleZk_base.spec";
// The governance the gate's doors ask; no scene compiles it.
import "../../../shared/models/VifiGovernance_cvl.spec";

// The parametric doors of both contracts, less a direct registerProofRequest, which only the gate may call.
// SCOPE: a direct registerProofRequest is in no invariant here; it runs only through the gate's bindProofRequest
definition EXCLUDED_FUNCTION_GZ(method f) returns bool =
    EXCLUDED_FUNCTION_OG(f) || EXCLUDED_FUNCTION_OZ(f)
    || f.selector == sig:OracleZk.registerProofRequest(bytes32, DataTypes.RateProofRequestParams).selector
    ;

// Both members' cores and the seam pins, without the pins on cells a door writes (the gate's registered row,
// OracleZk's bound request and its rest status): what an invariant's induction step may assume.
function setupOracleGateLinkedOracleZkCore(env e) {
    setupOracleGateCore(e);
    setupOracleZkCore(e);
    require(e.msg.sender != _OracleZk,
        "SCOPE: the linked OracleZk never opens a transaction, its calls into the gate run inside its own code");
    require(ghostOgCurrencyId == ghostOzCurrencyId,
        "SCOPE: both contracts are followed at the row of one currency id, the same on both sides of the seam");
}

function setupOracleGateLinkedOracleZk(env e) {
    setupOracleGateLinkedOracleZkCore(e);
    setupOracleGate(e);
    setupOracleZk(e);
}
