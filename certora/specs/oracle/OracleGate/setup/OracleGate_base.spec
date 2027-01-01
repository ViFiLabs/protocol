import "../../../shared/env.spec";
import "../../../shared/math.spec";
import "OracleGate_storage.spec";

using OracleGate as _OracleGate;

methods {
    function _OracleGate.zk() external returns (address) envfree;

    // SAFE: the proxy runs initialize inside its own constructor, and the initializer modifier refuses every later
    // call. There it creates the OracleZk proxy: no rule shows that the store runs this core's logic, or that it
    // records this gate.
    function _OracleGate.initialize(address) external => NONDET DELETE;
    // UNSAFE: an upgrade replaces the code and can write any slot; we lose every state an upgrade can leave, so no
    // rule or invariant of this scene says anything about one
    function _OracleGate.upgradeToAndCall(address, bytes) external => NONDET DELETE;

    // The guard ranges every setter enforces (OracleGateStorage), read through their getters, never retyped.
    function _OracleGate.BAND_BPS_MIN() external returns (uint64) envfree;
    function _OracleGate.BAND_BPS_MAX() external returns (uint64) envfree;
    function _OracleGate.MOVE_BPS_MIN() external returns (uint64) envfree;
    function _OracleGate.MOVE_BPS_MAX() external returns (uint64) envfree;
    function _OracleGate.TAU_O_MIN() external returns (uint64) envfree;
    function _OracleGate.TAU_O_MAX() external returns (uint64) envfree;
    function _OracleGate.TAU_M_MIN() external returns (uint64) envfree;
    function _OracleGate.TAU_M_MAX() external returns (uint64) envfree;
    function _OracleGate.TAU_STALE_MIN() external returns (uint64) envfree;
    function _OracleGate.TAU_STALE_MAX() external returns (uint64) envfree;

    // The admitted rates every rate write checks, both bounds exclusive (OracleGateStorage), read the same way.
    function _OracleGate.RATE_FLOOR() external returns (uint256) envfree;
    function _OracleGate.RATE_CEILING() external returns (uint256) envfree;
}

definition EXCLUDED_FUNCTION_OG(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// Boundaries / domain constants

// SAFE: retyped internal BPS = 10000 of OracleGateStorage.sol, the band and move denominator, which exposes no getter.
definition BPS_OG_CVL() returns mathint = 10000;

function setupBoundariesOracleGate() {
}

// Empty here: the floor attaches no neighbour model; a scene that models a neighbour overrides it in every spec
// its confs verify, and the scene with the real OracleZk keeps it empty.
function setupOracleGateModels() {
}

// Everything the setup pins but the registration of the pinned currency: what an invariant's induction step may
// assume, so the step that registers the pinned currency stays in every invariant's induction.
function setupOracleGateCore(env e) {
    setupEnv(e);
    setupBoundariesOracleGate();
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    require(_OracleGate.zk() != 0 && _OracleGate.zk() != _OracleGate,
        "TRUSTED: initialize creates the OracleZk proxy, a contract other than this one");
    require(ghostOgCurrencyId != to_bytes32(0),
        "SCOPE: registerCurrency refuses the zero id, so a registered currency is nonzero");
    setupOracleGateModels();
}

function setupOracleGate(env e) {
    setupOracleGateCore(e);
    require(ghostOgAcceptedRate128 != 0,
        "SCOPE: the currency is registered; OG-RV-05/06/08/10/12/14/16/18, OG-HL-17..21, OG-RC-07 cover the rest");
}
