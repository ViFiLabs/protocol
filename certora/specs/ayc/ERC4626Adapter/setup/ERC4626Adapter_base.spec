import "../../../shared/env.spec";
import "../../BaseAYCAdapter/setup/BaseAYCAdapter_base.spec";

using ERC4626AdapterHarness as _ERC4626Adapter;

methods {
    function _ERC4626Adapter.entered() external returns (bool) envfree;
    function _ERC4626Adapter.reentrancyGuardWord() external returns (uint256) envfree;
}

// Boundaries / domain constants
function setupBoundariesERC4626Adapter() {
}

// Empty here: the floor attaches no neighbour model; the scene's own layer pins its models, through an override
// in every spec its confs verify.
function setupERC4626AdapterModels() {
}

function setupERC4626Adapter(env e) {
    setupBaseAYCAdapter(e);
    setupBoundariesERC4626Adapter();
    setupReentrancyGuardTransient(_ERC4626Adapter);
    require(_ERC4626Adapter.reentrancyGuardWord() == 0,
        "SCOPE: transient storage is clear at a transaction's start");
    setupERC4626AdapterModels();
}

// BaseAYCAdapterStorage scalars

hook Sload uint256 val _ERC4626Adapter.principal {
    require(require_uint256(ghostAyPrincipal256) == val, "SAFE: binds the read to the USDC basis the adapter carries");
}

hook Sstore _ERC4626Adapter.principal uint256 val {
    ghostAyPrincipal256 = val;
}
