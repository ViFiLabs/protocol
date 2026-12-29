import "../../shared/env.spec";
import "../../shared/tokens/erc20.spec";
import "../../shared/tokens/safe_erc20.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/libraries/GenesisMath.spec";

// The keeper through its plain harness, the scene's compile entry (harnesses/VifiKeeperEntry.sol).
using VifiKeeperEntry as _VifiKeeper;
using UnlockRelay as _UnlockRelay;

methods {
    function _VifiKeeper.metaVifi() external returns (address) envfree;
    function _VifiKeeper.usdc() external returns (address) envfree;
    function _VifiKeeper.permit2() external returns (address) envfree;
}

definition EXCLUDED_FUNCTION_VK(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// Boundaries / domain constants

// SAFE: retyped internal GENESIS_NAV_TOLERANCE of VifiKeeper.sol, no getter; a genesis lowering navL by more refuses
definition GENESIS_NAV_TOLERANCE_VK_CVL() returns mathint = 1;

// SAFE: retyped internal IOTA and WAD of GenesisMath.sol, no getter; the stake is IOTA of the provision per WAD
definition IOTA_VK_CVL() returns mathint = 10^17;
definition WAD_VK_CVL() returns mathint = 10^18;

function setupBoundariesVifiKeeper() {
}

// The neighbour models' setup: none here; a spec that imports a neighbour layer overrides this with that layer's.
function setupVifiKeeperModels() {
}

function setupVifiKeeper(env e) {
    setupEnv(e);
    setupBoundariesVifiKeeper();
    setupERC20();
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    require(e.msg.sender != _UnlockRelay, "SCOPE: PoolManager only calls back (PoolManager.unlock)");
    require(!ghostUrLockedT, "SCOPE: the PoolManager's unlock lock is clear when a transaction begins");
    setupVifiKeeperModels();
}

// --- UnlockRelay transient lock ---

// Every keeper entry runs through unlock, which refuses while this lock is held. Not persistent: the lock is
// transient storage, which a reverted unlock rolls back with the call.
ghost bool ghostUrLockedT {
    init_state axiom !ghostUrLockedT;
}

hook Tload bool val _UnlockRelay.locked {
    require(ghostUrLockedT == val, "SAFE: binds the read to the PoolManager's unlock lock");
}

hook Tstore _UnlockRelay.locked bool val {
    ghostUrLockedT = val;
}
