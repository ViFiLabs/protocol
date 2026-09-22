// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/src/types/BeforeSwapDelta.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";

/// @notice The door on every vpAMM: a swap runs only when the core itself is holding v4's lock.
/// @dev THE SURFACE THIS CLOSES. `MetaVifi.rho(id)` reads live `slot0` off a pool opened with
/// `hooks: IHooks(address(0))`, so any outsider could move every mark that depends on it --
/// `dMark`, `navLP`, `navL`, `liquidCapacity`, and since the buffer floor landed, the floor as
/// well -- by swapping the pool and swapping back. The contracts recorded this twice as "KNOWN
/// MANIPULATION SURFACE, RECORDED RATHER THAN FIXED" and named the fix as "a role gate on this
/// entrypoint ... or a vpAMM hook -- a decision above this contract". The decision is made: the
/// vpAMM is not meant to be permissionlessly tradeable, so this REFUSES rather than detects.
/// @dev IT REFUSES RAW OUTSIDER SWAPS, AND THAT IS ALL IT DOES. It does NOT stop a user moving a
/// pool: `ViFiRouter.usdcToFiat` and `fiatToUsdc` are permissionless and reach
/// `MetaVifi.expansion` and `contraction`, which swap the vpAMM as the core, so they pass this
/// gate like any other first-party leg. Those moves are recorded by the core, which knows which
/// entrypoint ran, and `MetaVifi.marksClean` requires that none landed this block. This hook is
/// a layer beneath that gate, never a replacement for it (canon Remark 8a).
/// @dev THE GATE IS `sender == i_core`, AND THE CORE HOLDING THE LOCK IS WHAT MAKES THAT SOUND.
/// v4 hands a hook the UNLOCKER's address. `MetaVifi.expansion` and `contraction` unlock v4
/// themselves through `VpammSwapLib`, so `sender` is the core for a first-party leg and the
/// attacker's own contract for a direct `poolManager.swap` on a registered key. `ViFiRouter`
/// never appears here for a vpAMM, and that is deliberate: it is a PERMISSIONLESS contract, so a
/// gate naming it would authorize anyone who could get it to swap. "Was this swap ours" is
/// therefore a fact about who holds the lock, not a claim someone asserts and clears.
/// @dev ONE HOOK SERVES EVERY vpAMM, unlike `SSAMMHook`, whose base binds it to a single
/// `PoolKey`. Nothing here is per-pool at all, so the protocol pays one CREATE2 mine instead of
/// one per currency.
/// @dev THE FLAGS ARE `BEFORE_SWAP` AND NOTHING ELSE, which is measured and not a minimal-surface
/// reflex. No `BEFORE_SWAP_RETURNS_DELTA` and no dynamic fee, so the hook can refuse a swap and
/// can never reprice one -- it is a new contract in the path of every swap and should hold the
/// least power that does the job. The liquidity flags are absent because they are not needed:
/// `CoreLib.priceFrame` reads depth through `getPositionInfo(pid, positionManager, lower, upper,
/// bytes32(c.tokenId))`, scoped to the core's OWN position, so an outsider adding liquidity to a
/// vpAMM moves no quantity `liquidCapacity`, `realizationShare` or `residualDepth` reads. Price
/// is the only pool-wide quantity the marks touch, and only a swap moves price.
/// @dev **Competing-`PoolKey` trust assumption, inherited from `SSAMMHook` and weaker here.**
/// `PoolManager.initialize` is permissionless, so anyone may stand up a rival pool over the same
/// two tokens naming a different hook or none. That rival is a separate object with separate
/// reserves, and the residual risk lands on whoever resolves "the pool for this pair" by token
/// addresses rather than by the registered key. `MetaVifi.Currency.vpammKey` is the protocol's
/// defence: every first-party path swaps against the stored key. A rival key naming THIS hook is
/// not refused at initialize -- the hook is a singleton and binds nothing -- but such a pool is
/// not in the registry, so no mark reads it and the door protects a pool nobody values against.
contract VpammHook is BaseHook {
    using PoolIdLibrary for PoolKey;

    error UnauthorizedVpammSwap(PoolId id, address unlocker);
    error ZeroCore();

    /// @notice `MetaVifi`. The only address that may swap a vpAMM.
    /// @dev AN IMMUTABLE COMPARISON IS THE ENTIRE DOOR, and that is the point of the core
    /// holding v4's lock. v4 hands a hook the UNLOCKER's address, so when the core unlocks for
    /// itself, "was this swap ours" is a fact about who holds the lock rather than a claim
    /// anyone has to assert, maintain or remember to clear.
    address public immutable i_core;

    /// @dev `BaseHook`'s constructor calls `_validateHookAddress`, which reverts
    /// `HookAddressNotValid` unless this address really does encode `getHookPermissions`. The
    /// zero check therefore fires only at an already-mined address, which is the right order: a
    /// mis-mined salt is the louder failure and should be the one reported.
    constructor(IPoolManager _poolManager, address _core) BaseHook(_poolManager) {
        if (_core == address(0)) revert ZeroCore();
        i_core = _core;
    }

    /// @dev `beforeSwap` alone. See the contract header for why the liquidity flags are absent
    /// rather than merely unused, and why no return-delta or dynamic-fee flag is set.
    function getHookPermissions() public pure override returns (Hooks.Permissions memory permissions) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: false,
            beforeAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterAddLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: false,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    /// @dev `sender` IS THE UNLOCKER, NOT THE ORIGINAL CALLER, and that distinction is what
    /// makes this safe. `MetaVifi.expansion` and `contraction` unlock v4 themselves through
    /// `VpammSwapLib`, so `sender` is the core for a first-party leg and is the attacker's own
    /// contract for a direct `poolManager.swap` on a registered key. `ViFiRouter` never appears
    /// here for a vpAMM, which is deliberate: it is a PERMISSIONLESS contract and a gate that
    /// named it would authorize anyone who could get it to swap.
    /// @dev THE HOOK HOLDS NO STATE, AND THE RECORD IT WOULD NEED LIVES IN THE CORE INSTEAD. Every
    /// swap that passes here has `sender == i_core`, whether a user routed it or the protocol
    /// initiated it, so this contract cannot tell the two apart. `MetaVifi` can, because it
    /// knows whether `expansion` or `removeDepth` ran, which is why `userMovedAt` is there.
    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (sender != i_core) revert UnauthorizedVpammSwap(key.toId(), sender);
        return (BaseHook.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }
}
