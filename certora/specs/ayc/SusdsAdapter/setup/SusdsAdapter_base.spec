import "../../../shared/env.spec";
import "../../BaseAYCAdapter/setup/BaseAYCAdapter_base.spec";

using SusdsAdapterHarness as _SusdsAdapter;

methods {
    function _SusdsAdapter.entered() external returns (bool) envfree;
    function _SusdsAdapter.reentrancyGuardWord() external returns (uint256) envfree;
    function _SusdsAdapter.getMaxPremiumBps() external returns (uint256) envfree;
}

// Boundaries / domain constants

// SAFE: retyped SUSDS_MAX_PREMIUM_BPS = 5000 and USDC_TO_SUSDS = 1e12 (par) of SusdsAdapter.sol; no getter exposes them
definition MAX_PREMIUM_BPS_AY_CVL() returns mathint = 5000;
definition USDC_TO_SUSDS_AY_CVL() returns mathint = 1000000000000;
// SAFE: retyped USDC, SUSDS and PSM3 of Addresses.sol, the compile time addresses the adapter calls; no getter
definition USDC_AY_CVL() returns address = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
definition SUSDS_AY_CVL() returns address = 0x5875eEE11Cf8398102FdAd704C9E96607675467a;
definition PSM3_AY_CVL() returns address = 0x1601843c5E9bC251A3272907010AFa41Fa18347E;

function setupBoundariesSusdsAdapter() {
}

// Empty here: the floor attaches no neighbour model; the scene's own layer pins its models, through an override
// in every spec its confs verify.
function setupSusdsAdapterModels() {
}

function setupSusdsAdapter(env e) {
    setupBaseAYCAdapter(e);
    setupBoundariesSusdsAdapter();
    setupReentrancyGuardTransient(_SusdsAdapter);
    require(_SusdsAdapter.reentrancyGuardWord() == 0,
        "SCOPE: transient storage is clear at a transaction's start");
    setupSusdsAdapterModels();
}

// BaseAYCAdapterStorage scalars

hook Sload uint256 val _SusdsAdapter.principal {
    require(require_uint256(ghostAyPrincipal256) == val, "SAFE: binds the read to the USDC basis the adapter carries");
}

hook Sstore _SusdsAdapter.principal uint256 val {
    ghostAyPrincipal256 = val;
}
