import "../../../shared/env.spec";
import "../../../shared/tokens/erc20.spec";
import "../../../shared/tokens/safe_erc20.spec";
import "../../../shared/models/ReentrancyGuardTransient_cvl.spec";
import "../../../shared/math.spec";

methods {
}

definition EXCLUDED_FUNCTION_AY(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// Boundaries / domain constants

// SAFE: retyped literal 10_000 of BaseAYCAdapter.valuationInUSDC and internal BPS of SusdsAdapter.sol; no getter
definition BPS_AY_CVL() returns mathint = 10000;
// SAFE: retyped literal 10_000 of AycLib.sol, the core's admission ceiling on maxGainBps; no getter
definition MAX_GAIN_BPS_AY_CVL() returns mathint = 10000;

function setupBoundariesBaseAYCAdapter() {
}

function setupBaseAYCAdapter(env e) {
    setupEnv(e);
    setupBoundariesBaseAYCAdapter();
    setupERC20();
    require(e.msg.value == 0, "SCOPE: no function of either adapter is payable");
}

// BaseAYCAdapterStorage scalars
// Declared once here so the shared rule body reads one name; each adapter's floor hooks it through its own alias.

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostAyPrincipal256 {
    init_state axiom ghostAyPrincipal256 == 0;
    axiom ghostAyPrincipal256 >= 0 && ghostAyPrincipal256 <= max_uint256;
}
