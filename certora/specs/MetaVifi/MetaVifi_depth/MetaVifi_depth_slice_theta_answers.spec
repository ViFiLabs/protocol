// A live currency answers theta, no revert. Own file: it runs on the termination library's theta harness alone.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/libraries/ssAMMMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../setup/depth/MetaVifi_depth_slice_removal_tie.spec";

// The termination gate's theta arm, TerminationLib.theta over the real library, against a revert: a live currency,
// its ssAMM hook answering its views as the bare reads they are.

// The shipped tie reads the harness through this alias; this spec names the harness it runs on.
using TerminationLibThetaDepthHarness as _AirlockDepth;

methods {
    function _AirlockDepth.theta(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.fiatTokenOf(bytes32) external returns (address) envfree;
    function _AirlockDepth.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _AirlockDepth.poolReserves(bytes32) external returns (uint256, uint256) envfree;
    function _AirlockDepth.isTerminated(bytes32) external returns (bool) envfree;
    function _AirlockDepth.parkedFiatOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.poolManagerOf() external returns (address) envfree;
    // SAFE: the ssAMM hook's invariantD view, readD of its reserves times its frozen scales at its amplification;
    // those scalings cannot overflow, and the solve is the ssAMMMath model
    function _.invariantD() external => thetaHookInvariantDCVL() expect uint256 UNRESOLVED;
}

function thetaHookInvariantDCVL() returns uint256 {
    uint256 reserve0;
    uint256 reserve1;
    reserve0, reserve1 = thetaHookReservesCVL();
    uint256 scale0;
    uint256 scale1;
    scale0, scale1 = thetaHookScalesCVL();
    return readDSsAMMMathCVL(require_uint256(reserve0 * scale0), require_uint256(reserve1 * scale1),
        thetaHookAmplificationCVL());
}

// The hook's two reserves in token units, each read from the hook's own 128-bit storage.
function thetaHookReservesCVL() returns (uint256, uint256) {
    uint256 reserve0;
    uint256 reserve1;
    require(reserve0 <= max_uint128 && reserve1 <= max_uint128,
        "SAFE: the hook keeps each reserve in uint128 storage (ssAMMHook.reserve0, reserve1)");
    return (reserve0, reserve1);
}

// The hook's two frozen decimal scales, each 10 ** (18 - decimals) for a leg of at most 18 decimals.
function thetaHookScalesCVL() returns (uint256, uint256) {
    uint256 scale0;
    uint256 scale1;
    require(scale0 <= 10 ^ 18 && scale1 <= 10 ^ 18,
        "SAFE: a frozen scale is 10 ** (18 - decimals), a leg above 18 decimals refused (ssAMMHook.wadScale)");
    return (scale0, scale1);
}

// The hook's amplification, stored in uint64 when the proxy is built: any value.
function thetaHookAmplificationCVL() returns uint256 {
    uint256 a;
    require(a <= max_uint64, "SAFE: the hook keeps its amplification in uint64 storage (ssAMMHook.amplification)");
    return a;
}

// --- reverts ---

// MV-RV-173: a live currency's theta read never reverts.
// NOTE: The theta read takes the hook's reserves, scales and amplification and the currency's genesis D alone; no
// token balance or supply enters it.
// UNSAFE: the stable pool's invariantD and its D solve are models here and never revert; SS-RV-41 checks the view
rule rvMvTheThetaReadAnswersAtALiveCurrency(bytes32 id) {
    setupERC20();
    bool registered = _AirlockDepth.fiatTokenOf(id) != 0;
    bool live = !_AirlockDepth.isTerminated(id);
    require(registered && live, "SCOPE: a registered live currency, as the gate's loop reads");

    _AirlockDepth.theta@withrevert(id);

    assert(!lastReverted, "the theta read answers at a live currency");
}
