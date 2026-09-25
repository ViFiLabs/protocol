// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/src/types/BeforeSwapDelta.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {MetaVifi} from "src/core/MetaVifi.sol";

/*
__      __                              _    _             _
\ \    / /                             | |  | |           | |
 \ \  / / __   __ _ _ __ ___  _ __ ___ | |__| | ___   ___ | | __
  \ \/ / '_ \ / _` | '_ ` _ \| '_ ` _ \|  __  |/ _ \ / _ \| |/ /
   \  /| |_) | (_| | | | | | | | | | | | |  | | (_) | (_) |   <
    \/ | .__/ \__,_|_| |_| |_|_| |_| |_|_|  |_|\___/ \___/|_|\_\
       | |
       |_|
*/

/// @notice The vpAMM door (D108): one hook for every currency's RT/FT vpAMM. Only the core's bound
/// factory may open a pool naming it, only MetaVifi may swap the pool or add depth to it, and
/// nobody may donate to it.
/// @dev v4 hands a hook the address that called `PoolManager.swap` or `modifyLiquidity`, not the
/// address that unlocked. The core makes both calls itself: it adds depth inside VifiKeeper's lock
/// and swaps inside whoever holds the lock, including a VARQ pool swap run inside a router's lock.
/// So `sender == MetaVifi` admits every path the protocol uses and refuses every other caller.
/// @dev IT HOLDS NO PER-POOL STATE. Removal needs no check, since only a position's owner can
/// shrink it and the core is the only owner.
/// @dev ONLY THE FACTORY OPENS A POOL NAMING THIS DOOR. A currency's FT and RT are the factory's
/// next two CREATEs, so their addresses are known before `createCurrency` runs. Without this gate a
/// stranger could initialize that exact key first, and the factory's own `initialize` would then
/// revert `PoolAlreadyInitialized` for good. The factory is read off the core at call time, as
/// `VarqHook` reads it, so the core's one-shot `setFactory` is the only authority. A pool the
/// factory opens over tokens that are not a currency's still admits no one but the core, so it
/// stays inert.
/// @dev DONATIONS ARE REFUSED FOR EVERY SENDER. The core never donates, and a donation is the only
/// way fee growth could reach the core's position on a fee-0 pool, so refusing it keeps the
/// position's `feesAccrued` at zero (D109).
contract VpammHook is BaseHook {
    /// @notice An address other than the core's bound factory tried to initialize a pool naming
    /// this door.
    error UnauthorizedVpammInitialize(address sender);
    /// @notice An address other than the core tried to swap the vpAMM.
    error UnauthorizedVpammSwap(address sender);
    /// @notice An address other than the core tried to add liquidity to the vpAMM.
    error UnauthorizedVpammLiquidity(address sender);
    /// @notice Someone tried to donate to the vpAMM. Every sender is refused.
    error UnauthorizedVpammDonation(address sender);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     State variables                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The one address this door admits.
    address internal immutable i_metaVifi;

    /// @dev The core is the only constructor argument besides the PoolManager, so the door is mined
    /// after the core is deployed and before the factory, which takes the door's address.
    constructor(IPoolManager _poolManager, address _metaVifi) BaseHook(_poolManager) {
        i_metaVifi = _metaVifi;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Hooks                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Admits the core's bound factory alone, so no one can open a currency's vpAMM before
    /// genesis does.
    function _beforeInitialize(address sender, PoolKey calldata, uint160) internal view override returns (bytes4) {
        if (sender != MetaVifi(i_metaVifi).factory()) revert UnauthorizedVpammInitialize(sender);
        return this.beforeInitialize.selector;
    }

    /// @dev Admits the core alone. The returned delta is zero, so the swap prices on the pool's own
    /// liquidity exactly as a hookless pool would.
    function _beforeSwap(address sender, PoolKey calldata, SwapParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (sender != i_metaVifi) revert UnauthorizedVpammSwap(sender);
        return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    /// @dev Admits the core alone, so the core's position is the pool's only liquidity.
    function _beforeAddLiquidity(address sender, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4)
    {
        if (sender != i_metaVifi) revert UnauthorizedVpammLiquidity(sender);
        return this.beforeAddLiquidity.selector;
    }

    /// @dev Refuses every sender, the core included, since the core never donates.
    function _beforeDonate(address sender, PoolKey calldata, uint256, uint256, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert UnauthorizedVpammDonation(sender);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Getter functions                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The core this door admits. The factory checks it names the core it registers into.
    function metaVifi() external view returns (address) {
        return i_metaVifi;
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory p) {
        p.beforeInitialize = true;
        p.beforeAddLiquidity = true;
        p.beforeSwap = true;
        p.beforeDonate = true;
    }
}
