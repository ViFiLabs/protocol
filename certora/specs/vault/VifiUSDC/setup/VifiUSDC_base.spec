import "../../../shared/env.spec";
import "../../../shared/tokens/erc20.spec";
import "../../../shared/tokens/safe_erc20.spec";
import "../../../shared/models/ReentrancyGuardTransient_cvl.spec";
import "../../../shared/math.spec";
import "core/VifiUSDC_storage.spec";

using VifiUSDCHarness as _VifiUSDC;

// The vault share's _balances, _allowances and _totalSupply are mirrored by the ERC20 model's ghosts keyed by
// _VifiUSDC; the token model's external entries stay unresolved, so the share's own ERC20 code always runs.

methods {
    function _VifiUSDC.asset() external returns (address) envfree;
    function _VifiUSDC.metaVifiExt() external returns (address) envfree;
    function _VifiUSDC.governanceExt() external returns (address) envfree;
    function _VifiUSDC.usdcExt() external returns (address) envfree;
    function _VifiUSDC.entered() external returns (bool) envfree;
    function _VifiUSDC.reentrancyGuardWord() external returns (uint256) envfree;

    // SAFE: the call writes no state; it answers as the token model's decimals()
    function ERC4626._tryGetAssetDecimals(address asset_) internal returns (bool, uint8)
        => vuTryGetAssetDecimalsCVL(asset_);

    // SAFE: the proxy runs initialize once, inside its own constructor, and the initializer modifier refuses every
    // later call. The harness constructor writes what it writes
    function _VifiUSDC.initialize(uint64, uint64) external => NONDET DELETE;
    // UNSAFE: an upgrade replaces the code and can write any slot; we lose every state an upgrade can leave, so no
    // rule or invariant of this scene says anything about one
    function _VifiUSDC.upgradeToAndCall(address, bytes) external => NONDET DELETE;
}

// The answer of OZ ERC4626's decimals probe of the asset: success, with exactly the token model's decimals() answer.
function vuTryGetAssetDecimalsCVL(address asset_) returns (bool, uint8) {
    return (true, require_uint8(ghostERC20Decimals8[asset_]));
}

definition EXCLUDED_FUNCTION_VU(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// Boundaries / domain constants

// SAFE: retyped the first epoch initialize writes; no getter
definition FIRST_EPOCH_VU_CVL() returns mathint = 1;

// SAFE: retyped MIN_EPOCH_PARAM and MAX_EPOCH_PARAM; no getter
definition MIN_EPOCH_PARAM_VU_CVL() returns mathint = 86400;
definition MAX_EPOCH_PARAM_VU_CVL() returns mathint = 2592000;

// SAFE: retyped the four fee ceilings and BPS; no getter
definition MAX_ENTRY_FEE_BPS_VU_CVL() returns mathint = 100;
definition MAX_EXIT_FEE_BPS_VU_CVL() returns mathint = 100;
definition MAX_MGMT_FEE_BPS_VU_CVL() returns mathint = 200;
definition MAX_PERF_FEE_BPS_VU_CVL() returns mathint = 2000;
definition BPS_VU_CVL() returns mathint = 10000;

// SAFE: retyped the deposit, dust and friction limits; no getter
definition MIN_FIRST_DEPOSIT_VU_CVL() returns mathint = 1000000;
definition MAX_DUST_CLEAR_VU_CVL() returns mathint = 32;
definition MAX_CLAIM_FRICTION_VU_CVL() returns mathint = 10;

// SAFE: retyped USDC_TO_WAD and SHARE_PRICE_TO_USDC; no getter
definition USDC_TO_WAD_VU_CVL() returns mathint = 10^12;
definition SHARE_PRICE_TO_USDC_VU_CVL() returns mathint = 10^30;

// SAFE: retyped the offset, WAD and year literals; no getter
definition DECIMALS_OFFSET_VU_CVL() returns mathint = 12;
definition WAD_VU_CVL() returns mathint = 10^18;
definition SECONDS_PER_YEAR_VU_CVL() returns mathint = 31536000;

// The bounded regime: at most two epochs in a redeem controller's list at the start of every call. A request inside
// the call may open a third; the conf loop_iter 3 covers a walk over three entries.
definition MAX_CONTROLLER_EPOCHS() returns mathint = 2;

function setupBoundariesVifiUSDC() {
    require(forall address c. ghostVuControllerEpochsLength[c] <= MAX_CONTROLLER_EPOCHS(),
        "UNSAFE: each controller's epoch list holds at most two entries at the start of every call");
}

// The neighbour models' setup: none here; a spec that imports a neighbour layer overrides this with that layer's.
function setupVifiUSDCModels() {
}

function setupVifiUSDC(env e) {
    setupEnv(e);
    setupBoundariesVifiUSDC();
    setupERC20();
    setupReentrancyGuardTransient(_VifiUSDC);
    require(_VifiUSDC.reentrancyGuardWord() == 0,
        "SCOPE: transient storage is clear at a transaction's start");
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    require(_VifiUSDC.asset() != _VifiUSDC,
        "TRUSTED: the deployed asset is USDC, a contract other than the vault");
    require(ghostVuEpochIndex64 >= FIRST_EPOCH_VU_CVL() && ghostVuSettlementEpoch64 >= FIRST_EPOCH_VU_CVL(),
        "PROVED: epochIndexAtLeastOne, settlementEpochAtLeastOne");
    require(ghostVuEpochIndexAtStart64 == ghostVuEpochIndex64
        && ghostVuSettlementEpochAtStart64 == ghostVuSettlementEpoch64
        && ghostVuHighWaterMarkAtStart256 == ghostVuHighWaterMark256
        && ghostVuLastFeeAccrualAtStart64 == ghostVuLastFeeAccrual64,
        "SAFE: binds the cursors and marks as the call begins");
    setupVifiUSDCModels();
}
